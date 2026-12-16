package core

import (
	"context"
	"net/http"
	"testing"
)

func TestProviderRequestDefaultsUserAgent(t *testing.T) {
	request, err := providerRequest(context.Background(), HTTPRequest{
		Method: http.MethodGet,
		URL:    "https://example.com/",
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := request.Header.Get("User-Agent"); got != UserAgent {
		t.Fatalf("default User-Agent = %q, want %q", got, UserAgent)
	}
}

func TestProviderRequestKeepsDeclaredUserAgent(t *testing.T) {
	request, err := providerRequest(context.Background(), HTTPRequest{
		Method: http.MethodGet,
		URL:    "https://example.com/",
		Header: map[string]string{"user-agent": "Custom/1.0"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := request.Header.Get("User-Agent"); got != "Custom/1.0" {
		t.Fatalf("User-Agent = %q, want Custom/1.0", got)
	}
}
