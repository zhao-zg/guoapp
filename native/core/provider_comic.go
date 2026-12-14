package core

import "context"

type ComicPage struct {
	URL     string `json:"url"`
	Referer string `json:"referer,omitempty"`
}

type ComicPages struct {
	Pages []ComicPage `json:"pages"`
}

type ComicProvider interface {
	ComicPages(ctx context.Context, task Task) (ComicPages, error)
}

type AddressAllowlist interface {
	AllowedAddress(raw string) (bool, error)
}
