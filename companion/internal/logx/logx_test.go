package logx

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCapped(t *testing.T) {
	old := Max
	Max = 4096
	defer func() { Max = old }()
	p := filepath.Join(t.TempDir(), "navtok.log")
	c, err := Open(p, nil)
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 1000; i++ {
		c.Write([]byte(strings.Repeat("x", 40) + "\n"))
	}
	c.Write([]byte("last line\n"))
	c.Close()
	b, _ := os.ReadFile(p)
	if int64(len(b)) > Max || !strings.HasSuffix(string(b), "last line\n") || !strings.HasPrefix(string(b), "xxxx") {
		t.Fatalf("size %d", len(b))
	}
}

func TestRotateAndMask(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "navtok.log")
	old := Max
	Max = 200
	defer func() { Max = old }()
	c, err := Open(p, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	Init(c)
	defer Init(os.Stderr)
	for i := 0; i < 20; i++ {
		Printf("line %d https://discord.com/api/webhooks/123/SECRET", i)
	}
	a, _ := os.ReadFile(p)
	b, _ := os.ReadFile(p + ".1")
	if len(b) == 0 || int64(len(a)) > Max {
		t.Fatalf("no rotation: %d / %d bytes", len(a), len(b))
	}
	if strings.Contains(string(a)+string(b), "SECRET") {
		t.Fatal("token in log")
	}
}
