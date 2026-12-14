package core

import (
	"context"
	"fmt"
	"testing"
	"time"
)

func fillNativeReads(t *testing.T, engine *nativeEngine) []func() {
	t.Helper()
	finishes := make([]func(), 0, 16)
	for index := 0; index < 16; index += 1 {
		_, finish, err := engine.beginRead(context.Background(), nativeInput{
			Session:  fmt.Sprintf("busy-%d", index),
			Sequence: 1,
		})
		if err != nil {
			t.Fatalf("占满读取名额失败: %v", err)
		}
		finishes = append(finishes, finish)
	}
	return finishes
}

func TestBeginReadQueuesWhenBusy(t *testing.T) {
	engine := &nativeEngine{}
	finishes := fillNativeReads(t, engine)
	defer func() {
		for _, finish := range finishes {
			finish()
		}
	}()

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	result := make(chan error, 1)
	go func() {
		_, finish, err := engine.beginRead(ctx, nativeInput{
			Session:  "queued",
			Sequence: 1,
		})
		if err == nil {
			finish()
		}
		result <- err
	}()

	select {
	case err := <-result:
		t.Fatalf("名额已满时应排队而不是失败: %v", err)
	case <-time.After(20 * time.Millisecond):
	}

	finishes[0]()
	select {
	case err := <-result:
		if err != nil {
			t.Fatalf("名额释放后应继续执行: %v", err)
		}
	case <-time.After(time.Second):
		t.Fatal("名额释放后排队的读取没有继续")
	}
}

func TestCancelReadAbortsQueuedRead(t *testing.T) {
	engine := &nativeEngine{}
	finishes := fillNativeReads(t, engine)
	defer func() {
		for _, finish := range finishes {
			finish()
		}
	}()

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	result := make(chan error, 1)
	go func() {
		_, finish, err := engine.beginRead(ctx, nativeInput{
			Session:  "queued",
			Sequence: 1,
		})
		if err == nil {
			finish()
		}
		result <- err
	}()
	time.Sleep(20 * time.Millisecond)

	engine.cancelRead(nativeInput{Session: "queued", Sequence: 1})
	select {
	case err := <-result:
		if err != context.Canceled {
			t.Fatalf("取消排队的读取应返回 context.Canceled，得到 %v", err)
		}
	case <-time.After(time.Second):
		t.Fatal("取消后排队中的读取没有退出")
	}
}
