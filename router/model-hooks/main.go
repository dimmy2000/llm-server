// Command modelhooks — трансформ-шов перед llama-swap (OpenAI-совместимый
// роутер моделей dimmy-server).
//
// Два хука из плана исправления tool-calls (тикет «Вердикт: причины и план
// исправления», карта qwen38-toolcalls):
//
//  1. tool_choice: любое *принуждение* (required / any / именованная функция)
//     переписывается в "auto". NInfer не исполняет принуждение и отвечает 400
//     «requires that exact function to be called, which NInfer cannot
//     guarantee» — запрос до модели не доходит (F3).
//
//  2. reasoning_effort: max/xhigh/high выживают только при completion-бюджете
//     >= full_budget_min; ниже — понижаются по тирам (F4: thinking без потолка
//     съедает весь бюджет, finish_reason=length, пустой content, ни одного
//     tool_call).
//
// Всё остальное — другие модели, другие пути, неизвестные параметры —
// передаётся байт-в-байт. Ошибка трансформации никогда не роняет запрос:
// тело пересылается исходным, случай пишется в лог.
//
// Шов осознанно стоит ПЕРЕД роутером, а не в bifrost: образ bifrost v2.7.0 —
// статический musl-бинарник, Go-плагины (.so) в нём не загружаются, а
// декларативные рычаги bifrost (datasheet-override) не выражают условие по
// бюджету. На этом месте шов закрывает оба пути к модели: bifrost(nas)->шов и
// клиенты, идущие к роутеру напрямую.
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"sync/atomic"
	"syscall"
	"time"
)

// version подставляется сборкой: -ldflags "-X main.version=..."
var version = "dev"

const (
	defaultConfigPath = "/etc/modelhooks/config.json"
	defaultListen     = ":8080"
	defaultForcedTo   = "auto"
	defaultFullBudget = 16384
	// Как httpMaxBodySize у llama-swap (40 MiB): шов не должен быть щедрее роутера.
	defaultMaxBodyBytes int64 = 40 << 20
	// Ответ роутера на ошибке читается целиком, но не больше: snippet идёт в лог.
	maxErrorSnippet int64 = 256 << 10
	// loopbackAuthority — Host/Origin, которые шов выставляет запросу к роутеру.
	// NInfer 0.16.11+ слушает 127.0.0.1 и по умолчанию отбивает 403 любой
	// запрос с не-loopback Host или Origin (защита loopback-сервера от
	// DNS rebinding и cross-origin браузера). Шов — единственный публичный
	// вход (:8080), а движок доступен только из docker-сети через llama-swap,
	// поэтому нормализация здесь возвращает штатную доступность и сохраняет
	// защиту движка для всех остальных путей.
	loopbackAuthority = "127.0.0.1"
)

// knownEfforts — множество reasoning_effort, которое принимает NInfer
// (openai_chat_request.cpp: «reasoning_effort must be one of none, minimal,
// low, medium, high, xhigh, max, or adaptive»). Конфиг с иными значениями —
// ошибка запуска, а не 400 на каждом запросе.
var knownEfforts = map[string]bool{
	"none": true, "minimal": true, "low": true, "medium": true,
	"high": true, "xhigh": true, "max": true, "adaptive": true,
}

// defaultDowngradeFrom и defaultTiers — померено на живом движке capy-flash
// v0.16.11 (llama-swap :8080, 2026-12-04, запрос «рассуждай максимально
// подробно…»): max/xhigh/high при бюджете 128…2048 дают reasoning_tokens ==
// бюджет, finish_reason=length и пустой content; low на 512 ещё может съесть
// весь бюджет, но с 1024 даёт content; none даёт content при любом бюджете;
// minimal на Qwen3.8 сводится к low движком, отдельным тиром не является.
// Значит у самого низа лестницы thinking выключается целиком, а не понижается.
var defaultDowngradeFrom = []string{"max", "xhigh", "high"}

var defaultTiers = []tier{
	{MaxBudget: 1024, Effort: "none"},
	{MaxBudget: 4096, Effort: "low"},
	{MaxBudget: 16384, Effort: "medium"},
}

// tier: budget < MaxBudget -> Effort (тиры упорядочены по возрастанию MaxBudget,
// последний обязан совпадать с Effort.FullBudgetMin).
type tier struct {
	MaxBudget int    `json:"max_budget"`
	Effort    string `json:"effort"`
}

type toolChoiceCfg struct {
	Enabled  *bool  `json:"enabled"`
	ForcedTo string `json:"forced_to"`
}

type effortCfg struct {
	Enabled       *bool    `json:"enabled"`
	FullBudgetMin int      `json:"full_budget_min"`
	DowngradeFrom []string `json:"downgrade_from"`
	Tiers         []tier   `json:"tiers"`
}

type config struct {
	Listen       string        `json:"listen"`
	Upstream     string        `json:"upstream"`
	Models       []string      `json:"models"`
	MaxBodyBytes int64         `json:"max_body_bytes"`
	DryRun       bool          `json:"dry_run"`
	LogAll       bool          `json:"log_all"`
	ToolChoice   toolChoiceCfg `json:"tool_choice"`
	Effort       effortCfg     `json:"effort"`

	path        string
	loadedAt    time.Time
	modelSet    map[string]bool
	downgrade   map[string]bool
	toolEnabled bool
	effortOpen  bool
}

func loadConfig(path string) (*config, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("конфиг %s: %w", path, err)
	}
	cfg := &config{}
	dec := json.NewDecoder(bytes.NewReader(raw))
	if err := dec.Decode(cfg); err != nil {
		return nil, fmt.Errorf("конфиг %s: разбор JSON: %w", path, err)
	}
	cfg.path = path
	cfg.loadedAt = time.Now().UTC()
	if err := cfg.normalize(); err != nil {
		return nil, fmt.Errorf("конфиг %s: %w", path, err)
	}
	return cfg, nil
}

func (c *config) normalize() error {
	if c.Listen == "" {
		c.Listen = defaultListen
	}
	if c.Upstream == "" {
		return errors.New("upstream обязателен (адрес llama-swap, напр. http://llama-swap:8080)")
	}
	u, err := url.Parse(c.Upstream)
	if err != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https") {
		return fmt.Errorf("upstream %q: нужен http(s)-адрес с хостом", c.Upstream)
	}
	if len(c.Models) == 0 {
		return errors.New("models пуст: шов не знает, какие модели защищать")
	}
	if c.MaxBodyBytes <= 0 {
		c.MaxBodyBytes = defaultMaxBodyBytes
	}
	if c.ToolChoice.ForcedTo == "" {
		c.ToolChoice.ForcedTo = defaultForcedTo
	}
	if c.ToolChoice.ForcedTo != "auto" && c.ToolChoice.ForcedTo != "none" {
		return fmt.Errorf("tool_choice.forced_to %q: допускается auto или none", c.ToolChoice.ForcedTo)
	}
	if c.Effort.FullBudgetMin <= 0 {
		c.Effort.FullBudgetMin = defaultFullBudget
	}
	if len(c.Effort.DowngradeFrom) == 0 {
		c.Effort.DowngradeFrom = defaultDowngradeFrom
	}
	if len(c.Effort.Tiers) == 0 {
		c.Effort.Tiers = defaultTiers
	}
	prev := 0
	for i, t := range c.Effort.Tiers {
		if t.MaxBudget <= prev {
			return fmt.Errorf("effort.tiers[%d].max_budget %d: тиры обязаны идти по возрастанию", i, t.MaxBudget)
		}
		if t.Effort == "" || !knownEfforts[t.Effort] {
			return fmt.Errorf("effort.tiers[%d].effort %q: неизвестное NInfer-значение", i, t.Effort)
		}
		prev = t.MaxBudget
	}
	if prev != c.Effort.FullBudgetMin {
		return fmt.Errorf("верхний тир %d обязан равняться effort.full_budget_min %d", prev, c.Effort.FullBudgetMin)
	}

	c.modelSet = make(map[string]bool, len(c.Models))
	for _, m := range c.Models {
		if m == "" {
			return errors.New("models: пустая строка")
		}
		c.modelSet[m] = true
	}
	c.downgrade = make(map[string]bool, len(c.Effort.DowngradeFrom))
	for _, e := range c.Effort.DowngradeFrom {
		if !knownEfforts[e] {
			return fmt.Errorf("effort.downgrade_from %q: неизвестное NInfer-значение", e)
		}
		c.downgrade[e] = true
	}
	c.toolEnabled = c.ToolChoice.Enabled == nil || *c.ToolChoice.Enabled
	c.effortOpen = c.Effort.Enabled == nil || *c.Effort.Enabled
	return nil
}

// decision — что шов собирается сделать с запросом. Пишется в лог как есть:
// по этим строкам потом ищется регрессия (сколько запросов принуждалось,
// сколько ушло на понижение effort).
type decision struct {
	Model          string
	Path           string
	Budget         int64
	EffortFrom     string
	EffortTo       string
	ToolChoiceFrom string
	ToolChoiceTo   string
	DryRun         bool
}

func (d decision) fields() map[string]any {
	out := map[string]any{"model": d.Model, "path": d.Path}
	if d.Budget != 0 {
		out["budget"] = d.Budget
	}
	if d.EffortFrom != "" {
		out["effort_from"] = d.EffortFrom
		if d.EffortTo != "" {
			out["effort_to"] = d.EffortTo
		}
	}
	if d.ToolChoiceFrom != "" {
		out["tool_choice_from"] = d.ToolChoiceFrom
		if d.ToolChoiceTo != "" {
			out["tool_choice_to"] = d.ToolChoiceTo
		}
	}
	if d.DryRun {
		out["dry_run"] = true
	}
	return out
}

// toolChoiceChange: (новое значение, как выглядело исходное).
// Пустое новое значение = трогать не нужно.
func toolChoiceChange(cfg *config, raw json.RawMessage) (string, string) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || string(trimmed) == "null" {
		return "", ""
	}
	switch trimmed[0] {
	case '"':
		var s string
		if err := json.Unmarshal(trimmed, &s); err != nil {
			return "", ""
		}
		switch s {
		case "auto", "none":
			return "", s
		default:
			// required, any и любая другая строка = принуждение.
			return cfg.ToolChoice.ForcedTo, s
		}
	case '{':
		var obj map[string]json.RawMessage
		if err := json.Unmarshal(trimmed, &obj); err != nil {
			return "", ""
		}
		var kind string
		_ = json.Unmarshal(obj["type"], &kind)
		switch kind {
		case "function":
			// Именованная функция: NInfer такое не исполняет.
			return cfg.ToolChoice.ForcedTo, compact(trimmed)
		case "allowed_tools":
			mode := "auto"
			if m, ok := obj["mode"]; ok {
				_ = json.Unmarshal(m, &mode)
			}
			if mode == "required" || mode == "any" {
				return cfg.ToolChoice.ForcedTo, mode
			}
			return "", compact(trimmed)
		default:
			return "", compact(trimmed)
		}
	default:
		return "", compact(trimmed)
	}
}

// effortChange: (новое значение, исходное). Бюджет <= 0 (не задан или не
// число) — не гадаем: оставляем как есть.
func effortChange(cfg *config, raw json.RawMessage, budget int64) (string, string) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || string(trimmed) == "null" {
		return "", ""
	}
	var s string
	if err := json.Unmarshal(trimmed, &s); err != nil {
		return "", compact(trimmed)
	}
	if !cfg.downgrade[s] {
		return "", s
	}
	if budget <= 0 {
		return "", s
	}
	if budget >= int64(cfg.Effort.FullBudgetMin) {
		return "", s
	}
	for _, t := range cfg.Effort.Tiers {
		if budget < int64(t.MaxBudget) {
			return t.Effort, s
		}
	}
	return "", s
}

// completionBudget: основной ключ OpenAI-совместимого бюджета ответа, затем
// устаревший max_tokens. 0 = бюджет неизвестен.
func completionBudget(fields map[string]json.RawMessage) int64 {
	for _, key := range []string{"max_completion_tokens", "max_tokens"} {
		raw, ok := fields[key]
		if !ok {
			continue
		}
		var n float64
		if err := json.Unmarshal(raw, &n); err != nil {
			continue
		}
		if n > 0 {
			return int64(n)
		}
	}
	return 0
}

// transform применяет хуки к JSON-телу запроса. changed=false -> переслать тело
// исходным; err!=nil -> тело не разбиралось (не JSON-объект, нет model):
// переслать исходным и записать случай.
//
// Неизвестные поля сохраняются сырыми байтами (map[string]json.RawMessage),
// экранирование HTML выключено: переписывается только то, что изменили хуки.
func transform(cfg *config, path string, body []byte) (out []byte, changed bool, dec decision, err error) {
	var fields map[string]json.RawMessage
	if uerr := json.Unmarshal(body, &fields); uerr != nil {
		return nil, false, decision{}, fmt.Errorf("тело не JSON-объект: %w", uerr)
	}
	var model string
	if uerr := json.Unmarshal(fields["model"], &model); uerr != nil {
		return nil, false, decision{}, errors.New("в теле нет строкового поля model")
	}
	if !cfg.modelSet[model] {
		return nil, false, decision{}, nil
	}

	dec = decision{Model: model, Path: path, DryRun: cfg.DryRun}
	dec.Budget = completionBudget(fields)

	if cfg.toolEnabled {
		if to, from := toolChoiceChange(cfg, fields["tool_choice"]); to != "" {
			dec.ToolChoiceFrom, dec.ToolChoiceTo = from, to
			if !cfg.DryRun {
				fields["tool_choice"] = json.RawMessage(strconv.Quote(to))
			}
		} else if from != "" {
			dec.ToolChoiceFrom = from
		}
	}
	if cfg.effortOpen {
		if to, from := effortChange(cfg, fields["reasoning_effort"], dec.Budget); to != "" {
			dec.EffortFrom, dec.EffortTo = from, to
			if !cfg.DryRun {
				fields["reasoning_effort"] = json.RawMessage(strconv.Quote(to))
			}
		} else if from != "" {
			dec.EffortFrom = from
		}
	}

	rewritten := dec.ToolChoiceTo != "" || dec.EffortTo != ""
	if !rewritten || cfg.DryRun {
		return nil, false, dec, nil
	}
	marshaled, merr := marshalFields(fields)
	if merr != nil {
		return nil, false, dec, fmt.Errorf("сборка тела после трансформации: %w", merr)
	}
	return marshaled, true, dec, nil
}

func marshalFields(fields map[string]json.RawMessage) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(fields); err != nil {
		return nil, err
	}
	return bytes.TrimRight(buf.Bytes(), "\n"), nil
}

func compact(raw []byte) string {
	var buf bytes.Buffer
	if err := json.Compact(&buf, raw); err != nil {
		return string(raw)
	}
	s := buf.String()
	const limit = 160
	if len(s) > limit {
		return s[:limit] + "…"
	}
	return s
}

type shunt struct {
	cfg    atomic.Pointer[config]
	proxy  atomic.Pointer[httputil.ReverseProxy]
	stats  *statCounter
	logger *log.Logger
	start  time.Time
}

// serveHTTP: служебные пути шва (/healthz, /modelhooks/stats) не уходят на
// роутер; POST /v1/* проходит трансформацию; всё остальное — прозрачно.
func (s *shunt) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	cfg := s.cfg.Load()
	switch {
	case r.URL.Path == "/healthz":
		writeJSON(w, http.StatusOK, map[string]any{
			"status":     "ok",
			"version":    version,
			"upstream":   cfg.Upstream,
			"models":     cfg.Models,
			"dry_run":    cfg.DryRun,
			"config_at":  cfg.loadedAt,
			"started_at": s.start,
		})
	case r.URL.Path == "/modelhooks/stats":
		writeJSON(w, http.StatusOK, s.stats.snapshot())
	case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/v1/"):
		s.serveTransformed(cfg, w, r)
	default:
		s.stats.add("requests", 1)
		s.proxy.Load().ServeHTTP(w, r)
	}
}

func (s *shunt) serveTransformed(cfg *config, w http.ResponseWriter, r *http.Request) {
	s.stats.add("requests", 1)

	// Сжатое тело разобрать нельзя: прозрачная пересылка, случай виден в логе.
	if enc := r.Header.Get("Content-Encoding"); enc != "" {
		s.stats.add("passthroughEncoded", 1)
		s.log("passthrough", map[string]any{"path": r.URL.Path, "reason": "content_encoding", "encoding": enc})
		s.proxy.Load().ServeHTTP(w, r)
		return
	}

	body, rerr := io.ReadAll(http.MaxBytesReader(w, r.Body, cfg.MaxBodyBytes))
	if rerr != nil {
		var over *http.MaxBytesError
		if errors.As(rerr, &over) {
			s.stats.add("bodyTooLarge", 1)
			s.log("body_too_large", map[string]any{"path": r.URL.Path, "limit": cfg.MaxBodyBytes})
			http.Error(w, "request body too large", http.StatusRequestEntityTooLarge)
			return
		}
		s.log("body_read_error", map[string]any{"path": r.URL.Path, "error": rerr.Error()})
		http.Error(w, "failed to read request body", http.StatusBadGateway)
		return
	}

	out, changed, dec, terr := transform(cfg, r.URL.Path, body)
	if terr != nil {
		s.stats.add("transformErrors", 1)
		s.log("transform_error", map[string]any{"path": r.URL.Path, "error": terr.Error()})
		out, changed = body, false
	}
	switch {
	case changed:
		s.stats.add("transforms", 1)
		if dec.ToolChoiceTo != "" {
			s.stats.add("toolChoiceRewrites", 1)
		}
		if dec.EffortTo != "" {
			s.stats.add("effortRewrites", 1)
		}
		s.log("transform", dec.fields())
	case cfg.LogAll && dec.Model != "":
		s.log("passthrough", dec.fields())
	}

	if changed {
		r.Body = io.NopCloser(bytes.NewReader(out))
		r.ContentLength = int64(len(out))
		r.Header.Del("Transfer-Encoding")
	} else {
		r.Body = io.NopCloser(bytes.NewReader(body))
		r.ContentLength = int64(len(body))
	}
	s.proxy.Load().ServeHTTP(w, r)
}

func newProxy(cfg *config, s *shunt) (*httputil.ReverseProxy, error) {
	target, err := url.Parse(cfg.Upstream)
	if err != nil {
		return nil, err
	}
	p := httputil.NewSingleHostReverseProxy(target)
	// NewSingleHostReverseProxy меняет URL, но сохраняет клиентский Host:
	// до движка доезжает bifrost/LAN-адрес, и NInfer 0.16.11+ отвечает
	// 403 (см. loopbackAuthority). Приводим Host и Origin к loopback —
	// клиент видит обычный ответ, а защита движка остаётся включённой для
	// прямых обращений. X-Forwarded-For ReverseProxy добавляет сам.
	director := p.Director
	p.Director = func(req *http.Request) {
		director(req)
		req.Host = loopbackAuthority
		if req.Header.Get("Origin") != "" {
			req.Header.Set("Origin", "http://"+loopbackAuthority)
		}
	}
	// -1: сбрасывать каждый чанк сразу (SSE-стримы; else llama-swap держит
	// ответ в буфере и клиент видит всплески вместо токенов).
	p.FlushInterval = -1
	// ResponseHeaderTimeout не ставим: пока llama-swap поднимает движок
	// (healthCheckTimeout 600s), запрос может ждать минуты. Таймаут шва
	// превратил бы холодный старт в 502.
	p.Transport = &http.Transport{
		MaxIdleConns:        128,
		MaxIdleConnsPerHost: 64,
		IdleConnTimeout:     90 * time.Second,
	}
	p.ErrorHandler = func(w http.ResponseWriter, r *http.Request, err error) {
		s.stats.add("upstreamErrors", 1)
		s.log("upstream_error", map[string]any{"path": r.URL.Path, "error": err.Error()})
		http.Error(w, "upstream unavailable", http.StatusBadGateway)
	}
	p.ModifyResponse = func(res *http.Response) error {
		// Ошибка роутера — в лог: по signature (400 про tool_choice) видно,
		// закрыт ли F3. Стримы не читаем.
		if res.StatusCode < 400 || strings.Contains(res.Header.Get("Content-Type"), "event-stream") {
			return nil
		}
		full, rerr := io.ReadAll(io.LimitReader(res.Body, maxErrorSnippet))
		_ = res.Body.Close()
		if rerr != nil && rerr != io.EOF {
			res.Body = io.NopCloser(bytes.NewReader(full))
			s.log("upstream_status", map[string]any{"path": res.Request.URL.Path, "status": res.StatusCode, "read_error": rerr.Error()})
			return nil
		}
		res.Body = io.NopCloser(bytes.NewReader(full))
		s.log("upstream_status", map[string]any{
			"path":   res.Request.URL.Path,
			"status": res.StatusCode,
			"body":   compact(full),
		})
		return nil
	}
	return p, nil
}

func (s *shunt) log(event string, fields map[string]any) {
	record := make(map[string]any, len(fields)+2)
	record["ts"] = time.Now().UTC().Format(time.RFC3339Nano)
	record["event"] = event
	for k, v := range fields {
		record[k] = v
	}
	line, err := json.Marshal(record)
	if err != nil {
		s.logger.Print(`{"event":"log_marshal_error","error":"` + err.Error() + `"}`)
		return
	}
	s.logger.Print(string(line))
}

func (s *shunt) reload() {
	cfg, err := loadConfig(s.cfg.Load().path)
	if err != nil {
		s.log("reload_failed", map[string]any{"error": err.Error()})
		return
	}
	p, err := newProxy(cfg, s)
	if err != nil {
		s.log("reload_failed", map[string]any{"error": err.Error()})
		return
	}
	s.cfg.Store(cfg)
	s.proxy.Store(p)
	s.log("reload", map[string]any{
		"models":   cfg.Models,
		"dry_run":  cfg.DryRun,
		"upstream": cfg.Upstream,
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(v)
}

func healthcheck(listen string) int {
	host := strings.TrimSpace(listen)
	if host == "" || strings.HasPrefix(host, ":") {
		host = "127.0.0.1" + host
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "http://"+host+"/healthz", nil)
	if err != nil {
		fmt.Fprintln(os.Stderr, "healthcheck:", err)
		return 1
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		fmt.Fprintln(os.Stderr, "healthcheck:", err)
		return 1
	}
	defer res.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(res.Body, 4096))
	if res.StatusCode != http.StatusOK {
		fmt.Fprintf(os.Stderr, "healthcheck: /healthz -> %d\n", res.StatusCode)
		return 1
	}
	return 0
}

func main() {
	configPath := flag.String("config", envOr("HOOKS_CONFIG", defaultConfigPath), "путь к конфигу")
	doHealthcheck := flag.Bool("healthcheck", false, "опросить /healthz у работающего процесса и выйти (нужно для healthcheck в образе scratch)")
	showVersion := flag.Bool("version", false, "версия и выход")
	flag.Parse()

	if *showVersion {
		fmt.Println(version)
		return
	}

	cfg, err := loadConfig(*configPath)
	if err != nil {
		log.Fatal(err)
	}

	s := &shunt{
		stats:  newStatCounter(),
		logger: log.New(os.Stdout, "", 0),
		start:  time.Now().UTC(),
	}
	p, err := newProxy(cfg, s)
	if err != nil {
		log.Fatal(err)
	}
	s.cfg.Store(cfg)
	s.proxy.Store(p)

	if *doHealthcheck {
		os.Exit(healthcheck(cfg.Listen))
	}

	srv := &http.Server{
		Addr:              cfg.Listen,
		Handler:           s,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
		// ReadTimeout/WriteTimeout нет: стрим ответа может идти минуты.
	}

	signals := make(chan os.Signal, 4)
	signal.Notify(signals, syscall.SIGHUP, syscall.SIGINT, syscall.SIGTERM)

	shutdown := make(chan struct{})
	go func() {
		for sig := range signals {
			switch sig {
			case syscall.SIGHUP:
				s.reload()
			default:
				s.log("shutdown", map[string]any{"signal": sig.String()})
				ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
				defer cancel()
				if err := srv.Shutdown(ctx); err != nil {
					s.log("shutdown_error", map[string]any{"error": err.Error()})
				}
				close(shutdown)
				return
			}
		}
	}()

	s.log("start", map[string]any{
		"version":  version,
		"listen":   cfg.Listen,
		"upstream": cfg.Upstream,
		"models":   cfg.Models,
		"dry_run":  cfg.DryRun,
		"config":   cfg.path,
	})

	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
	<-shutdown
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
