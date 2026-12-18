package core

import "context"

type ComicPage struct {
	URL     string `json:"url"`
	Referer string `json:"referer,omitempty"`
	Text    string `json:"text,omitempty"`
}

type ComicPages struct {
	Pages []ComicPage `json:"pages"`
}

type ComicProvider interface {
	ComicPages(ctx context.Context, task Task) (ComicPages, error)
}

type ComicImageFetcher interface {
	ComicImage(ctx context.Context, address, referer string) ([]byte, error)
}

type AddressAllowlist interface {
	AllowedAddress(raw string) (bool, error)
}
