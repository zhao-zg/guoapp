package core

import (
	"context"
	"errors"
)

type LibraryKind struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Style string `json:"style,omitempty"`
}

type LibraryPage struct {
	Items   []Drama `json:"items"`
	HasMore bool    `json:"hasMore"`
}

type LibraryProvider interface {
	LibraryKinds() []LibraryKind
	LibraryItems(ctx context.Context, kind string, page int) (LibraryPage, error)
	LibraryWrite(ctx context.Context, kind string, drama Drama, add bool) error
}

var ErrLibraryWriteUnsupported = errors.New("该站源不支持写入收藏")
