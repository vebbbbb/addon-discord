//go:build linux

package platform

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestAutostartEntry(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	if err := SetAutoStart(true); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(AutostartFile())
	if err != nil || !strings.Contains(string(b), "Exec=\"") || !strings.Contains(string(b), "Type=Application") {
		t.Fatalf("%s %v", b, err)
	}
	if err := SetAutoStart(false); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(AutostartFile()); !os.IsNotExist(err) {
		t.Fatal("not removed")
	}
	if SetAutoStart(false) != nil {
		t.Fatal("removing twice must be fine")
	}
}

func TestSingleInstanceLock(t *testing.T) {
	t.Setenv("NAVTOK_HOME", t.TempDir())
	if !SingleInstance(0) {
		t.Fatal("first lock")
	}
	// a second open file description on the same lock file must fail to lock
	held := lockFile
	lockFile = nil
	if SingleInstance(300 * 1e6) {
		t.Fatal("second instance got the lock")
	}
	held.Close()
	if !SingleInstance(0) {
		t.Fatal("lock not free after close")
	}
}

// A helper process (this test binary again) holds navtok.lock like a running NAVTOK; StopRunning
// must find it by the pid in the lock file, stop it and report that it is gone.
func TestStopRunning(t *testing.T) {
	if os.Getenv("NAVTOK_TEST_HOLDER") == "1" {
		if !SingleInstance(0) {
			os.Exit(2)
		}
		time.Sleep(time.Minute)
		os.Exit(0)
	}
	dir := t.TempDir()
	t.Setenv("NAVTOK_HOME", dir)
	if stopped, running := StopRunning(time.Second); stopped || running {
		t.Fatalf("nothing runs: stopped=%v running=%v", stopped, running)
	}
	cmd := exec.Command(os.Args[0], "-test.run=^TestStopRunning$")
	cmd.Env = append(os.Environ(), "NAVTOK_TEST_HOLDER=1", "NAVTOK_HOME="+dir)
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	go func() { _ = cmd.Wait() }()
	deadline := time.Now().Add(5 * time.Second)
	for {
		if b, _ := os.ReadFile(filepath.Join(dir, "navtok.lock")); len(b) > 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("holder never took the lock")
		}
		time.Sleep(50 * time.Millisecond)
	}
	stopped, running := StopRunning(5 * time.Second)
	if !stopped || running {
		t.Fatalf("stopped=%v running=%v", stopped, running)
	}
}
