package core

import (
	"context"
	"errors"
	"strings"
	"time"
)

type nativeReadRequest struct {
	sequence int64
	cancel   context.CancelFunc
	updated  time.Time
}

func validNativeRead(session string, sequence int64) bool {
	return sequence > 0 && len(session) > 0 && len(session) <= 128 &&
		strings.IndexFunc(session, func(r rune) bool {
			return !(r >= '0' && r <= '9' || r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || strings.ContainsRune("-_:.", r))
		}) < 0
}

func (engine *nativeEngine) beginRead(ctx context.Context, session string, sequence int64) (context.Context, func(), error) {
	if !validNativeRead(session, sequence) {
		return nil, nil, errors.New("请求标记无效")
	}
	for {
		if err := ctx.Err(); err != nil {
			return nil, nil, err
		}
		engine.readMu.Lock()
		engine.prepareReadsLocked()
		previous := engine.reads[session]
		if sequence <= previous.sequence {
			engine.readMu.Unlock()
			return nil, nil, context.Canceled
		}
		if previous.cancel != nil {
			previous.cancel()
		}
		if engine.readCount >= 16 {
			changed := engine.readsChanged
			if changed == nil {
				changed = make(chan struct{})
				engine.readsChanged = changed
			}
			engine.readMu.Unlock()
			select {
			case <-changed:
			case <-ctx.Done():
				return nil, nil, ctx.Err()
			}
			continue
		}
		work, cancel := context.WithCancel(ctx)
		engine.reads[session] = nativeReadRequest{sequence: sequence, cancel: cancel, updated: time.Now()}
		engine.readCount++
		engine.readMu.Unlock()
		finish := func() {
			cancel()
			engine.readMu.Lock()
			defer engine.readMu.Unlock()
			engine.readCount--
			if request := engine.reads[session]; request.sequence == sequence {
				request.cancel, request.updated = nil, time.Now()
				engine.reads[session] = request
			}
			engine.notifyReadsLocked()
		}
		return work, finish, nil
	}
}

func (engine *nativeEngine) notifyReadsLocked() {
	if engine.readsChanged != nil {
		close(engine.readsChanged)
	}
	engine.readsChanged = make(chan struct{})
}

func (engine *nativeEngine) prepareReadsLocked() {
	if engine.reads == nil {
		engine.reads = map[string]nativeReadRequest{}
	}
	for key, request := range engine.reads {
		if request.cancel == nil && time.Since(request.updated) > 15*time.Minute {
			delete(engine.reads, key)
		}
	}
}

func (engine *nativeEngine) cancelRead(session string, sequence int64) {
	if !validNativeRead(session, sequence) {
		return
	}
	engine.readMu.Lock()
	defer engine.readMu.Unlock()
	engine.prepareReadsLocked()
	previous := engine.reads[session]
	if sequence < previous.sequence {
		return
	}
	if previous.cancel != nil {
		previous.cancel()
	}
	engine.reads[session] = nativeReadRequest{sequence: sequence, updated: time.Now()}
	engine.notifyReadsLocked()
}
