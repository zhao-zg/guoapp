package core

import (
	"context"
	"fmt"
	"net/http"
	"testing"
	"time"
)

func TestSearchLaneConcurrency(t *testing.T) {
	limiter := newRequestLimiter(2, 0)
	if got := limiter.searchConcurrency; got != searchLaneMinConcurrency {
		t.Fatalf("搜索车道并发 = %d，想要 %d", got, searchLaneMinConcurrency)
	}

	releases := make(chan func(), searchLaneMaxConcurrency)
	for index := 0; index < searchLaneMinConcurrency; index++ {
		index := index
		go func() {
			request, err := http.NewRequest(http.MethodGet, fmt.Sprintf("https://lane%d.example.com/api", index), nil)
			if err != nil {
				return
			}
			release, err := limiter.acquire(WithSearchLane(context.Background()), request)
			if err != nil {
				return
			}
			releases <- release
		}()
	}

	held := make([]func(), 0, searchLaneMinConcurrency)
	for len(held) < searchLaneMinConcurrency {
		select {
		case release := <-releases:
			held = append(held, release)
		case <-time.After(2 * time.Second):
			t.Fatalf("只拿到 %d 个并发名额", len(held))
		}
	}

	ctx, cancel := context.WithTimeout(context.Background(), 100*time.Millisecond)
	defer cancel()
	request, err := http.NewRequest(http.MethodGet, "https://lane-over.example.com/api", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := limiter.acquire(WithSearchLane(ctx), request); err == nil {
		t.Fatal("搜索车道已满仍然拿到名额")
	}
	for _, release := range held {
		release()
	}
}

func TestSearchLaneConcurrencyScalesWithCatalog(t *testing.T) {
	cases := map[int]int{1: 6, 3: 6, 6: 12, 10: 16}
	for catalog, want := range cases {
		if got := searchLaneConcurrency(catalog); got != want {
			t.Fatalf("目录并发 %d 时搜索并发 = %d，想要 %d", catalog, got, want)
		}
	}
}
