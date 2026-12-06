package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestWriteFileAtomicKeepsTheOldVersion(t *testing.T) {
	p := filepath.Join(t.TempDir(), "state.json")
	if err := WriteFileAtomic(p, []byte("one")); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(p + ".bak"); !os.IsNotExist(err) {
		t.Fatal("no backup of a file that did not exist")
	}
	if err := WriteFileAtomic(p, []byte("two")); err != nil {
		t.Fatal(err)
	}
	if b, _ := os.ReadFile(p); string(b) != "two" {
		t.Fatalf("file %q", b)
	}
	if b, _ := os.ReadFile(p + ".bak"); string(b) != "one" {
		t.Fatalf("backup %q", b)
	}
	if _, err := os.Stat(p + ".tmp"); !os.IsNotExist(err) {
		t.Fatal("temp file left behind")
	}
}
