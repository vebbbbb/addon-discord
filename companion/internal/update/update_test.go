package update

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNewer(t *testing.T) {
	for _, c := range []struct {
		a, b string
		want bool
	}{{"v1.0.1", "1.0.0", true}, {"v1.0.0", "v1.0.0", false}, {"v0.9.9", "1.0.0", false}, {"v2.0.0-rc1", "1.9.9", true}, {"v1.10.0", "v1.9.0", true}, {"v1,0,9", "v1.0.4", true}, {"v1.0.9", "v1,0,9", false}} {
		if Newer(c.a, c.b) != c.want {
			t.Errorf("%s vs %s", c.a, c.b)
		}
	}
}

func TestLatest(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/repos/o/r/releases/latest" {
			w.WriteHeader(404)
			return
		}
		w.Write([]byte(`{"tag_name":"v1.2.0","assets":[{"name":"` + AssetName + `","browser_download_url":"x"}]}`))
	}))
	defer srv.Close()
	APIBase = srv.URL
	r, err := Latest(context.Background(), srv.Client(), "o/r")
	if err != nil || r.Tag != "v1.2.0" || r.Assets[0].Name != AssetName {
		t.Fatal(r, err)
	}
}

func TestApplyVerifiesChecksumAndHost(t *testing.T) {
	good := bytes.Repeat([]byte("N"), 2<<20)
	sum := sha256.Sum256(good)
	sums := hex.EncodeToString(sum[:]) + "  " + AssetName + "\n"
	body := good
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, SumsName) {
			io.WriteString(w, sums)
			return
		}
		w.Write(body)
	}))
	defer srv.Close()
	oldBase, oldExe := DownloadBase, executable
	defer func() { DownloadBase, executable = oldBase, oldExe }()
	DownloadBase = srv.URL
	exe := filepath.Join(t.TempDir(), "navtok")
	os.WriteFile(exe, []byte("old version"), 0o755)
	executable = func() (string, error) { return exe, nil }
	rel := func(base string) *Release {
		r := &Release{Tag: "v9.9.9"}
		for _, n := range []string{AssetName, SumsName} {
			r.Assets = append(r.Assets, struct {
				Name string `json:"name"`
				URL  string `json:"browser_download_url"`
			}{n, base + "/o/r/releases/download/v9.9.9/" + n})
		}
		return r
	}
	ctx := context.Background()
	// 1. tampered download: refused, old executable untouched
	body = append([]byte("evil"), good[4:]...)
	if err := Apply(ctx, srv.Client(), rel(srv.URL), "o/r"); err == nil || !strings.Contains(err.Error(), "checksum") {
		t.Fatalf("tampered: %v", err)
	}
	if b, _ := os.ReadFile(exe); string(b) != "old version" {
		t.Fatal("old executable was replaced")
	}
	// 2. asset from another host or repo: refused
	if err := Apply(ctx, srv.Client(), rel("https://evil.example"), "o/r"); err == nil {
		t.Fatal("foreign host accepted")
	}
	if err := Apply(ctx, srv.Client(), rel(srv.URL), "other/repo"); err == nil {
		t.Fatal("foreign repo accepted")
	}
	// 3. good download: replaced, old kept as .old
	body = good
	if err := Apply(ctx, srv.Client(), rel(srv.URL), "o/r"); err != nil {
		t.Fatal(err)
	}
	if b, _ := os.ReadFile(exe); !bytes.Equal(b, good) {
		t.Fatal("not replaced")
	}
	if b, _ := os.ReadFile(exe + ".old"); string(b) != "old version" {
		t.Fatal("old version not kept")
	}
}
