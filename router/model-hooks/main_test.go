package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

const baseConfig = `{"upstream":"http://llama-swap:8080","models":["qwen3.8-27b"]}`

func mustConfig(t *testing.T, body string) *config {
	t.Helper()
	path := t.TempDir() + "/config.json"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatalf("запись конфига: %v", err)
	}
	cfg, err := loadConfig(path)
	if err != nil {
		t.Fatalf("loadConfig: %v", err)
	}
	return cfg
}

func decode(t *testing.T, raw []byte) map[string]any {
	t.Helper()
	var out map[string]any
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("тело после трансформации не разбирается: %v (%s)", err, raw)
	}
	return out
}

func TestDefaultsMatchPlan(t *testing.T) {
	cfg := mustConfig(t, baseConfig)
	if cfg.Effort.FullBudgetMin != 16384 {
		t.Errorf("full_budget_min = %d, ожидаем 16384 (порог из плана)", cfg.Effort.FullBudgetMin)
	}
	if len(cfg.Effort.Tiers) != 3 || cfg.Effort.Tiers[0].MaxBudget != 1024 || cfg.Effort.Tiers[0].Effort != "none" ||
		cfg.Effort.Tiers[1].MaxBudget != 4096 || cfg.Effort.Tiers[1].Effort != "low" ||
		cfg.Effort.Tiers[2].MaxBudget != 16384 || cfg.Effort.Tiers[2].Effort != "medium" {
		t.Errorf("тира по умолчанию не соответствует плану: %+v", cfg.Effort.Tiers)
	}
	if cfg.ToolChoice.ForcedTo != "auto" {
		t.Errorf("tool_choice.forced_to = %q, ожидаем auto", cfg.ToolChoice.ForcedTo)
	}
	if !cfg.toolEnabled || !cfg.effortOpen {
		t.Error("оба хука обязаны быть включены по умолчанию")
	}
}

func TestToolChoiceHook(t *testing.T) {
	cfg := mustConfig(t, baseConfig)
	cases := []struct {
		name       string
		toolChoice string // JSON-значение поля, "" = поля нет
		wantTo     string // "" = не трогать
	}{
		{"required string", `"required"`, "auto"},
		{"any string", `"any"`, "auto"},
		{"named function", `{"type":"function","function":{"name":"retain"}}`, "auto"},
		{"allowed_tools required", `{"type":"allowed_tools","allowed_tools":[{"type":"function","function":{"name":"retain"}}],"mode":"required"}`, "auto"},
		{"allowed_tools any", `{"type":"allowed_tools","mode":"any"}`, "auto"},
		{"auto stays", `"auto"`, ""},
		{"none stays", `"none"`, ""},
		{"allowed_tools auto stays", `{"type":"allowed_tools","mode":"auto"}`, ""},
		{"custom stays", `{"type":"custom","custom":{"format":{"type":"text"}}}`, ""},
		{"absent stays", "", ""},
		{"null stays", `null`, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			body := `{"model":"qwen3.8-27b","messages":[{"role":"user","content":"x"}],"tools":[{"type":"function","function":{"name":"retain"}}]`
			if tc.toolChoice != "" {
				body += `,"tool_choice":` + tc.toolChoice
			}
			body += `}`
			out, changed, dec, err := transform(cfg, "/v1/chat/completions", []byte(body))
			if err != nil {
				t.Fatalf("transform: %v", err)
			}
			if (tc.wantTo != "") != changed {
				t.Fatalf("changed=%v при wantTo=%q", changed, tc.wantTo)
			}
			final := []byte(body)
			if changed {
				final = out
			}
			got := decode(t, final)["tool_choice"]
			if tc.wantTo == "" {
				if tc.toolChoice == "" {
					if got != nil {
						t.Fatalf("tool_choice появился: %v", got)
					}
					return
				}
				var want any
				if err := json.Unmarshal([]byte(tc.toolChoice), &want); err != nil {
					t.Fatal(err)
				}
				if !equalJSON(got, want) {
					t.Fatalf("tool_choice изменён: %v, ожидалось %v", got, want)
				}
				return
			}
			if got != tc.wantTo {
				t.Fatalf("tool_choice = %v, ожидалось %q", got, tc.wantTo)
			}
			if dec.ToolChoiceTo != tc.wantTo || dec.ToolChoiceFrom == "" {
				t.Errorf("в решении нет пары from/to: %+v", dec)
			}
		})
	}
}

func TestEffortHookTiers(t *testing.T) {
	cfg := mustConfig(t, baseConfig)
	cases := []struct {
		name   string
		effor  string // "" = поля нет
		budget string // JSON для max_completion_tokens; "" = поля нет
		want   string // "" = не трогать
	}{
		{"max при 2048 -> low", "max", `2048`, "low"},
		{"xhigh при 2048 -> low", "xhigh", `2048`, "low"},
		{"high при 2048 -> low", "high", `2048`, "low"},
		{"max при 4096 -> medium", "max", `4096`, "medium"},
		{"max при 512 -> none", "max", `512`, "none"},
		{"max при 1024 -> low", "max", `1024`, "low"},
		{"max при 256 -> none", "max", `256`, "none"},
		{"xhigh при 128 -> none", "xhigh", `128`, "none"},
		{"max при 8192 -> medium", "max", `8192`, "medium"},
		{"xhigh при 16383 -> medium", "xhigh", `16383`, "medium"},
		{"max при 16384 stays", "max", `16384`, ""},
		{"max при 32000 stays", "max", `32000`, ""},
		{"high без бюджета stays", "high", "", ""},
		{"medium не повышается", "medium", `32000`, ""},
		{"adaptive не трогается", "adaptive", `2048`, ""},
		{"minimal не трогается", "minimal", `2048`, ""},
		{"none не трогается", "none", `2048`, ""},
		{"без effort не выдумываем", "", `2048`, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			body := `{"model":"qwen3.8-27b","messages":[]`
			if tc.effor != "" {
				body += `,"reasoning_effort":"` + tc.effor + `"`
			}
			if tc.budget != "" {
				body += `,"max_completion_tokens":` + tc.budget
			}
			body += `}`
			out, changed, dec, err := transform(cfg, "/v1/chat/completions", []byte(body))
			if err != nil {
				t.Fatalf("transform: %v", err)
			}
			final := []byte(body)
			if changed {
				final = out
			}
			got := decode(t, final)["reasoning_effort"]
			if tc.want == "" {
				if changed {
					t.Fatalf("изменено при ожидании без изменений: %v", dec)
				}
				if tc.effor == "" && got != nil {
					t.Fatalf("reasoning_effort появился: %v", got)
				}
				if tc.effor != "" && got != tc.effor {
					t.Fatalf("reasoning_effort = %v, ожидалось %q", got, tc.effor)
				}
				return
			}
			if !changed || got != tc.want {
				t.Fatalf("reasoning_effort = %v, ожидалось %q (changed=%v)", got, tc.want, changed)
			}
			if dec.EffortFrom != tc.effor || dec.EffortTo != tc.want {
				t.Errorf("в решении нет пары from/to: %+v", dec)
			}
		})
	}
}

func TestBudgetKeyPreference(t *testing.T) {
	cfg := mustConfig(t, baseConfig)
	cases := []struct {
		name string
		body string
		want string
	}{
		{"legacy max_tokens", `{"model":"qwen3.8-27b","reasoning_effort":"max","max_tokens":2048}`, "low"},
		{"max_completion_tokens важнее", `{"model":"qwen3.8-27b","reasoning_effort":"max","max_tokens":32000,"max_completion_tokens":2048}`, "low"},
		{"null пропускается, берётся max_tokens", `{"model":"qwen3.8-27b","reasoning_effort":"max","max_completion_tokens":null,"max_tokens":8192}`, "medium"},
		{"ноль не считается бюджетом", `{"model":"qwen3.8-27b","reasoning_effort":"max","max_completion_tokens":0}`, ""},
		{"строковый бюджет не считается", `{"model":"qwen3.8-27b","reasoning_effort":"max","max_completion_tokens":"2048"}`, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			out, changed, _, err := transform(cfg, "/v1/chat/completions", []byte(tc.body))
			if err != nil {
				t.Fatalf("transform: %v", err)
			}
			final := []byte(tc.body)
			if changed {
				final = out
			}
			got := decode(t, final)["reasoning_effort"]
			if tc.want == "" {
				if changed {
					t.Fatalf("изменено: %+v", decode(t, final))
				}
				return
			}
			if got != tc.want {
				t.Fatalf("reasoning_effort = %v, ожидалось %q", got, tc.want)
			}
		})
	}
}

func TestScopeAndPreservation(t *testing.T) {
	cfg := mustConfig(t, baseConfig)

	t.Run("чужая модель не трогается", func(t *testing.T) {
		body := `{"model":"strata-iq3","reasoning_effort":"max","max_completion_tokens":2048,"tool_choice":"required"}`
		out, changed, dec, err := transform(cfg, "/v1/chat/completions", []byte(body))
		if err != nil {
			t.Fatalf("transform: %v", err)
		}
		if changed || dec.Model != "" {
			t.Fatalf("шов тронул чужую модель: changed=%v dec=%+v", changed, dec)
		}
		if out != nil {
			t.Errorf("для чужой модели тело возвращать не нужно: %s", out)
		}
	})

	t.Run("неизвестные параметры и контент сохраняются", func(t *testing.T) {
		body := `{"model":"qwen3.8-27b","messages":[{"role":"user","content":"<tools>retain</tools> & \"кавычки\""}],` +
			`"chat_template_kwargs":{"no_thinking":true},"my_debug":{"a":[1,2]},"metadata":{"k":"v"},` +
			`"reasoning_effort":"max","max_completion_tokens":2048,"tool_choice":"required","stream":true}`
		out, changed, _, err := transform(cfg, "/v1/chat/completions", []byte(body))
		if err != nil {
			t.Fatalf("transform: %v", err)
		}
		if !changed {
			t.Fatal("ожидается изменённое тело")
		}
		var before, after map[string]any
		if err := json.Unmarshal([]byte(body), &before); err != nil {
			t.Fatal(err)
		}
		after = decode(t, out)
		for _, key := range []string{"model", "messages", "chat_template_kwargs", "my_debug", "metadata", "stream", "max_completion_tokens"} {
			if !equalJSON(after[key], before[key]) {
				t.Errorf("поле %s изменено: %v vs %v", key, after[key], before[key])
			}
		}
		if after["reasoning_effort"] != "low" || after["tool_choice"] != "auto" {
			t.Errorf("хуки не применились: %v", after)
		}
		// HTML-экранирование выключено: контент идёт как был.
		if strings.Contains(string(out), "\\u003c") {
			t.Errorf("HTML-экранирование включено: %s", out)
		}
	})

	t.Run("dry_run считает, но не пишет", func(t *testing.T) {
		cfg := mustConfig(t, `{"upstream":"http://llama-swap:8080","models":["qwen3.8-27b"],"dry_run":true}`)
		body := `{"model":"qwen3.8-27b","reasoning_effort":"max","max_completion_tokens":2048,"tool_choice":"required"}`
		out, changed, dec, err := transform(cfg, "/v1/chat/completions", []byte(body))
		if err != nil {
			t.Fatalf("transform: %v", err)
		}
		if changed || out != nil {
			t.Fatalf("dry_run изменил тело: %s", out)
		}
		if dec.ToolChoiceTo != "auto" || dec.EffortTo != "low" || !dec.DryRun {
			t.Errorf("dry_run не посчитал решение: %+v", dec)
		}
	})

	t.Run("не-объект и отсутствие model — ошибка, не паника", func(t *testing.T) {
		for _, body := range []string{`[1,2]`, `not json`, `{"messages":[]}`} {
			if _, _, _, err := transform(cfg, "/v1/chat/completions", []byte(body)); err == nil {
				t.Errorf("для %q ожидалась ошибка", body)
			}
		}
	})
}

func TestConfigValidation(t *testing.T) {
	cases := []struct {
		name string
		body string
	}{
		{"нет upstream", `{"models":["qwen3.8-27b"]}`},
		{"upstream без хоста", `{"upstream":"llama-swap","models":["qwen3.8-27b"]}`},
		{"пустые models", `{"upstream":"http://x:1","models":[]}`},
		{"тиры не по возрастанию", `{"upstream":"http://x:1","models":["m"],"effort":{"tiers":[{"max_budget":16384,"effort":"medium"},{"max_budget":4096,"effort":"low"}]}}`},
		{"верхний тир не равен full_budget_min", `{"upstream":"http://x:1","models":["m"],"effort":{"full_budget_min":32768}}`},
		{"неизвестный effort в тире", `{"upstream":"http://x:1","models":["m"],"effort":{"tiers":[{"max_budget":16384,"effort":"ultra"}]}}`},
		{"неизвестный effort в downgrade_from", `{"upstream":"http://x:1","models":["m"],"effort":{"downgrade_from":["ultra"]}}`},
		{"forced_to не auto/none", `{"upstream":"http://x:1","models":["m"],"tool_choice":{"forced_to":"required"}}`},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, err := loadConfig(writeConfig(t, tc.body)); err == nil {
				t.Error("ожидалась ошибка конфигурации")
			}
		})
	}
}

func writeConfig(t *testing.T, body string) string {
	t.Helper()
	path := t.TempDir() + "/config.json"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	return path
}

// ---сквозные проверки шва (HTTP)---

type capture struct {
	method   string
	body     []byte
	transfer []string
	host     string
	origin   string
}

var captured map[string]*capture

func newShuntServer(t *testing.T, cfgBody string, sink io.Writer, handler http.HandlerFunc) *shunt {
	t.Helper()
	captured = map[string]*capture{}
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		captured[r.URL.Path] = &capture{
			method:   r.Method,
			body:     body,
			transfer: r.TransferEncoding,
			host:     r.Host,
			origin:   r.Header.Get("Origin"),
		}
		handler(w, r)
	}))
	t.Cleanup(upstream.Close)

	cfg := mustConfig(t, cfgBody)
	cfg.Upstream = upstream.URL
	s := &shunt{stats: newStatCounter(), logger: log.New(sink, "", 0), start: time.Now()}
	p, err := newProxy(cfg, s)
	if err != nil {
		t.Fatal(err)
	}
	s.cfg.Store(cfg)
	s.proxy.Store(p)
	return s
}

func TestShuntForwardsTransformedBody(t *testing.T) {
	s := newShuntServer(t, baseConfig, io.Discard, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"choices":[{"finish_reason":"tool_calls"}]}`))
	})
	body := `{"model":"qwen3.8-27b","messages":[{"role":"user","content":"x"}],"reasoning_effort":"max","max_completion_tokens":2048,"tool_choice":{"type":"function","function":{"name":"retain"}},"tools":[{"type":"function"}]}`
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/chat/completions", strings.NewReader(body)))

	if rec.Code != http.StatusOK {
		t.Fatalf("код ответа = %d", rec.Code)
	}
	got := captured["/v1/chat/completions"]
	if got == nil {
		t.Fatal("upstream не получен")
	}
	out := decode(t, got.body)
	if out["tool_choice"] != "auto" {
		t.Errorf("upstream получил tool_choice=%v", out["tool_choice"])
	}
	if out["reasoning_effort"] != "low" {
		t.Errorf("upstream получил reasoning_effort=%v", out["reasoning_effort"])
	}
	if out["messages"] == nil || out["tools"] == nil {
		t.Errorf("потеряны сообщения/tools: %s", got.body)
	}
	if len(got.transfer) != 0 {
		t.Errorf("шов послал тело chunked (%v), ожидался фиксированный размер", got.transfer)
	}
	if st := s.stats.snapshot(); st["transforms"] != 1 || st["tool_choice_rewrites"] != 1 || st["effort_rewrites"] != 1 {
		t.Errorf("счётчики: %v", st)
	}
}

func TestShuntNormalizesHostAndOriginForLoopbackEngine(t *testing.T) {
	s := newShuntServer(t, baseConfig, io.Discard, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{}`))
	})

	// Публичный вход принимает LAN/bifrost адрес; NInfer 0.16.11+ отбил бы
	// такой Host/Origin 403, поэтому до роутера должны дойти loopback-значения.
	req := httptest.NewRequest(http.MethodPost, "/v1/chat/completions",
		strings.NewReader(`{"model":"qwen3.8-27b","messages":[]}`))
	req.Host = "192.168.17.99:8080"
	req.Header.Set("Origin", "https://llm.dimmy-services.ru")
	s.ServeHTTP(httptest.NewRecorder(), req)

	got := captured["/v1/chat/completions"]
	if got == nil {
		t.Fatal("upstream не получен")
	}
	if got.host != "127.0.0.1" {
		t.Errorf("upstream Host = %q, ожидаем 127.0.0.1", got.host)
	}
	if got.origin != "http://127.0.0.1" {
		t.Errorf("upstream Origin = %q, ожидаем http://127.0.0.1", got.origin)
	}

	// GET без Origin: заголовок не должен появиться из ниоткуда.
	req = httptest.NewRequest(http.MethodGet, "/v1/models", nil)
	req.Host = "llm.dimmy-services.ru"
	s.ServeHTTP(httptest.NewRecorder(), req)
	got = captured["/v1/models"]
	if got == nil {
		t.Fatal("GET /v1/models не дошёл до роутера")
	}
	if got.host != "127.0.0.1" {
		t.Errorf("GET upstream Host = %q, ожидаем 127.0.0.1", got.host)
	}
	if got.origin != "" {
		t.Errorf("GET upstream Origin = %q, ожидаем отсутствие", got.origin)
	}
}

func TestShuntLeavesOtherPathsAndModelsAlone(t *testing.T) {
	original := `{"model":"strata-iq3","reasoning_effort":"max","tool_choice":"required"}`
	s := newShuntServer(t, baseConfig, io.Discard, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{}`))
	})

	// POST по модели вне скоупа: тело байт-в-байт
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/chat/completions", strings.NewReader(original)))
	if got := captured["/v1/chat/completions"]; got == nil || string(got.body) != original {
		t.Fatalf("чужая модель переписана: %+v", got)
	}

	// GET /v1/models проходит как есть
	rec = httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/v1/models", nil))
	if got := captured["/v1/models"]; got == nil || got.method != http.MethodGet {
		t.Error("GET /v1/models не дошёл до роутера")
	}

	// служебный путь шва не идёт на роутер
	rec = httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"dry_run":false`) {
		t.Errorf("/healthz: %d %s", rec.Code, rec.Body.String())
	}
	if captured["/healthz"] != nil {
		t.Error("/healthz ушёл на роутер")
	}
}

func TestShuntStreamsResponseUnbuffered(t *testing.T) {
	s := newShuntServer(t, baseConfig, io.Discard, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-cache")
		w.WriteHeader(http.StatusOK)
		for i := range 3 {
			_, _ = fmt.Fprintf(w, "data: chunk-%d\n\n", i)
			if fl, ok := w.(http.Flusher); ok {
				fl.Flush()
			}
		}
		_, _ = w.Write([]byte("data: [DONE]\n\n"))
	})
	body := `{"model":"qwen3.8-27b","stream":true,"reasoning_effort":"max","max_completion_tokens":2048}`
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/chat/completions", strings.NewReader(body)))

	if rec.Code != http.StatusOK {
		t.Fatalf("код = %d", rec.Code)
	}
	if ct := rec.Header().Get("Content-Type"); ct != "text/event-stream" {
		t.Errorf("Content-Type = %q", ct)
	}
	got := rec.Body.String()
	for _, want := range []string{"chunk-0", "chunk-1", "chunk-2", "[DONE]"} {
		if !strings.Contains(got, want) {
			t.Errorf("в стриме нет %q: %s", want, got)
		}
	}
	if out := decode(t, captured["/v1/chat/completions"].body); out["reasoning_effort"] != "low" {
		t.Errorf("стрим-запрос не трансформирован: %v", out)
	}
}

func TestShuntLogsEngineErrorSignature(t *testing.T) {
	var logs bytes.Buffer
	s := newShuntServer(t, baseConfig, &logs, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		_, _ = w.Write([]byte(`{"error":{"message":"tool_choice requires that exact function to be called, which NInfer cannot guarantee"}}`))
	})
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/chat/completions",
		strings.NewReader(`{"model":"qwen3.8-27b","tool_choice":"auto","messages":[]}`)))
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("код = %d, ожидаем 400 (шов не прячет ошибку роутера)", rec.Code)
	}
	if !strings.Contains(rec.Body.String(), "NInfer cannot guarantee") {
		t.Errorf("тело ошибки не дошло клиенту: %s", rec.Body.String())
	}
	line := logs.String()
	if !strings.Contains(line, `"event":"upstream_status"`) || !strings.Contains(line, "NInfer cannot guarantee") {
		t.Errorf("шов не записал signature роутера: %s", line)
	}
}

func TestShuntTransformErrorIsTransparent(t *testing.T) {
	s := newShuntServer(t, baseConfig, io.Discard, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{}`))
	})
	body := `{"model":"qwen3.8-27b","messages":` // битое JSON-тело
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/chat/completions", strings.NewReader(body)))
	if got := captured["/v1/chat/completions"]; got == nil || string(got.body) != body {
		t.Errorf("битое тело не переслано исходным: %+v", got)
	}
	if st := s.stats.snapshot(); st["transform_errors"] != 1 {
		t.Errorf("счётчик transform_errors = %d", st["transform_errors"])
	}
}

func TestShuntRejectsOversizedBody(t *testing.T) {
	s := newShuntServer(t, `{"upstream":"http://llama-swap:8080","models":["qwen3.8-27b"],"max_body_bytes":64}`, io.Discard, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	})
	pad := strings.Repeat("a", 4096)
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/chat/completions", strings.NewReader(`{"model":"qwen3.8-27b","pad":"`+pad+`"}`)))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("код = %d, ожидаем 413", rec.Code)
	}
	if captured["/v1/chat/completions"] != nil {
		t.Error("слишком большое тело ушло на роутер")
	}
}

// Формат строки журнала — часть контракта: по ней на приёмке ищут регрессию
// (сколько запросов принуждалось, сколько ушло на понижение effort).
func TestShuntLogsTransformDecision(t *testing.T) {
	var logs bytes.Buffer
	s := newShuntServer(t, baseConfig, &logs, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"id":"ok"}`))
	})
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/v1/chat/completions",
		strings.NewReader(`{"model":"qwen3.8-27b","messages":[],"reasoning_effort":"max","max_completion_tokens":2048,"tool_choice":"required"}`)))
	if rec.Code != http.StatusOK {
		t.Fatalf("код = %d", rec.Code)
	}
	line := logs.String()
	for _, want := range []string{
		`"event":"transform"`,
		`"tool_choice_from":"required"`,
		`"tool_choice_to":"auto"`,
		`"effort_from":"max"`,
		`"effort_to":"low"`,
		`"budget":2048`,
	} {
		if !strings.Contains(line, want) {
			t.Errorf("в журнале нет %s: %s", want, line)
		}
	}
}

func equalJSON(a, b any) bool {
	ja, _ := json.Marshal(a)
	jb, _ := json.Marshal(b)
	return string(ja) == string(jb)
}
