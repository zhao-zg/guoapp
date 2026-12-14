package core

import "context"

type NovelChapter struct {
	Title      string   `json:"title"`
	Paragraphs []string `json:"paragraphs"`
	NextID     string   `json:"nextId,omitempty"`
	PrevID     string   `json:"prevId,omitempty"`
}

type NovelProvider interface {
	NovelText(ctx context.Context, task Task) (NovelChapter, error)
}
