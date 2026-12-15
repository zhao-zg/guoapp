package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"
)

type bridgeActionFixture struct {
	Actions map[string]struct {
		TimeoutMS int64  `json:"timeoutMs"`
		Read      string `json:"read"`
	} `json:"actions"`
}

func TestNativeActionRegistryMatchesFixture(t *testing.T) {
	data, err := os.ReadFile(filepath.Join("..", "..", "test", "fixtures", "bridge", "actions.json"))
	if err != nil {
		t.Fatal(err)
	}
	var fixture bridgeActionFixture
	if err = json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Actions) != len(nativeActions) {
		t.Fatalf("fixture has %d actions, registry has %d", len(fixture.Actions), len(nativeActions))
	}
	readNames := map[readMode]string{readNone: "readNone", readAlways: "readAlways", readWithSession: "readWithSession"}
	for name, expected := range fixture.Actions {
		spec, found := nativeActions[name]
		if !found {
			t.Fatalf("action %s is missing from registry", name)
		}
		timeout := spec.timeout
		if timeout <= 0 {
			timeout = 60 * time.Second
		}
		if timeout.Milliseconds() != expected.TimeoutMS || readNames[spec.read] != expected.Read {
			t.Fatalf("action %s does not match fixture: %+v", name, spec)
		}
	}
}
