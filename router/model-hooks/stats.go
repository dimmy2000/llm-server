package main

import (
	"sync/atomic"
)

// counters — счётчики шва: по ним на приёмке видно, сколько запросов
// принуждалось tool_choice и сколько ушло на понижение effort.
type counters struct {
	requests           atomic.Int64
	transforms         atomic.Int64
	toolChoiceRewrites atomic.Int64
	effortRewrites     atomic.Int64
	transformErrors    atomic.Int64
	upstreamErrors     atomic.Int64
	passthroughEncoded atomic.Int64
	bodyTooLarge       atomic.Int64
}

type statCounter struct {
	c counters
}

func newStatCounter() *statCounter { return &statCounter{} }

func (s *statCounter) add(name string, n int64) {
	switch name {
	case "requests":
		s.c.requests.Add(n)
	case "transforms":
		s.c.transforms.Add(n)
	case "toolChoiceRewrites":
		s.c.toolChoiceRewrites.Add(n)
	case "effortRewrites":
		s.c.effortRewrites.Add(n)
	case "transformErrors":
		s.c.transformErrors.Add(n)
	case "upstreamErrors":
		s.c.upstreamErrors.Add(n)
	case "passthroughEncoded":
		s.c.passthroughEncoded.Add(n)
	case "bodyTooLarge":
		s.c.bodyTooLarge.Add(n)
	}
}

func (s *statCounter) snapshot() map[string]int64 {
	return map[string]int64{
		"requests":             s.c.requests.Load(),
		"transforms":           s.c.transforms.Load(),
		"tool_choice_rewrites": s.c.toolChoiceRewrites.Load(),
		"effort_rewrites":      s.c.effortRewrites.Load(),
		"transform_errors":     s.c.transformErrors.Load(),
		"upstream_errors":      s.c.upstreamErrors.Load(),
		"passthrough_encoded":  s.c.passthroughEncoded.Load(),
		"body_too_large":       s.c.bodyTooLarge.Load(),
	}
}
