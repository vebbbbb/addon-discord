// Package update is the optional self-update from GitHub Releases. It is OFF by default
// (config "self_update"); when off, NAVTOK never contacts anything but the webhook.
package update

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// AssetName is the release asset that is downloaded for this OS.
var AssetName = func() string {
	if runtime.GOOS == "windows" {
		return "NAVTOK.exe"
	}
	return "navtok-" + runtime.GOOS + "-" + runtime.GOARCH
}()

// Release is the subset of the GitHub API answer we use.
type Release struct {
	Tag    string `json:"tag_name"`
	Assets []struct {
		Name string `json:"name"`
		URL  string `json:"browser_download_url"`
	} `json:"assets"`
}

// APIBase can be overridden in tests.
var APIBase = "https://api.github.com"

// Latest fetches the latest release of repo ("owner/name").
func Latest(ctx context.Context, c *http.Client, repo string) (*Release, error) {
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, APIBase+"/repos/"+repo+"/releases/latest", nil)
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "NAVTOK-updater")
	resp, err := c.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil, fmt.Errorf("update: HTTP %d", resp.StatusCode)
	}
	var r Release
	return &r, json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&r)
}

// Newer reports whether tag (v1.2.3) is newer than current.
func Newer(tag, current string) bool {
	a, b := parse(tag), parse(current)
	for i := 0; i < 3; i++ {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return false
}

func parse(v string) [3]int {
	var out [3]int
	v = strings.TrimPrefix(strings.TrimPrefix(strings.TrimSpace(v), "v"), "V")
	v = strings.ReplaceAll(v, ",", ".") // "v1,0,9" typed by mistake
	v, _, _ = strings.Cut(v, "-")
	for i, p := range strings.SplitN(v, ".", 3) {
		out[i], _ = strconv.Atoi(p)
	}
	return out
}

// DownloadBase: release assets are only ever downloaded from
// <DownloadBase>/<repo>/releases/download/... (GitHub redirects to its own download host over HTTPS).
var DownloadBase = "https://github.com"

// executable is the file Apply replaces (a variable for tests).
var executable = os.Executable

// SumsName is the checksum file every release carries (scripts/build.sh).
const SumsName = "SHA256SUMS.txt"

func assetURL(r *Release, name, repo string) (string, error) {
	for _, a := range r.Assets {
		if a.Name == name {
			if !strings.HasPrefix(a.URL, DownloadBase+"/"+repo+"/releases/download/") {
				return "", fmt.Errorf("update: %s is not a download from the %s releases", name, repo)
			}
			return a.URL, nil
		}
	}
	return "", errors.New("update: release has no " + name)
}

// httpsOnly refuses redirects to anything but HTTPS (and more than 5 hops).
func httpsOnly(req *http.Request, via []*http.Request) error {
	if req.URL.Scheme != "https" && !strings.HasPrefix(DownloadBase, "http://") {
		return errors.New("update: refusing a redirect to " + req.URL.Scheme)
	}
	if len(via) >= 5 {
		return errors.New("update: too many redirects")
	}
	return nil
}

func get(ctx context.Context, c *http.Client, url string) (*http.Response, error) {
	cc := *c
	cc.CheckRedirect = httpsOnly
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "NAVTOK-updater")
	resp, err := cc.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != 200 {
		resp.Body.Close()
		return nil, fmt.Errorf("update: download HTTP %d", resp.StatusCode)
	}
	return resp, nil
}

// expectedSum reads the SHA-256 of name from the release's SHA256SUMS.txt.
func expectedSum(ctx context.Context, c *http.Client, r *Release, repo, name string) (string, error) {
	url, err := assetURL(r, SumsName, repo)
	if err != nil {
		return "", err
	}
	resp, err := get(ctx, c, url)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	if err != nil {
		return "", err
	}
	for _, line := range strings.Split(string(b), "\n") {
		f := strings.Fields(line)
		if len(f) == 2 && strings.TrimPrefix(f[1], "*") == name && len(f[0]) == 64 {
			return strings.ToLower(f[0]), nil
		}
	}
	return "", errors.New("update: " + SumsName + " has no checksum for " + name)
}

// Apply downloads the release asset for this platform, checks its SHA-256 against the release's
// SHA256SUMS.txt and only then swaps the executable (the old one is kept as .old and restored if
// the swap fails). Nothing is replaced when any step fails.
func Apply(ctx context.Context, c *http.Client, r *Release, repo string) error {
	url, err := assetURL(r, AssetName, repo)
	if err != nil {
		return err
	}
	want, err := expectedSum(ctx, c, r, repo, AssetName)
	if err != nil {
		return err
	}
	exe, err := executable()
	if err != nil {
		return err
	}
	resp, err := get(ctx, c, url)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	tmp := exe + ".new"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o755)
	if err != nil {
		return err
	}
	h := sha256.New()
	n, err := io.Copy(io.MultiWriter(f, h), io.LimitReader(resp.Body, 100<<20))
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil || n < 1<<20 {
		os.Remove(tmp)
		return fmt.Errorf("update: bad download (%d bytes): %v", n, err)
	}
	if got := hex.EncodeToString(h.Sum(nil)); got != want {
		os.Remove(tmp)
		return fmt.Errorf("update: checksum mismatch for %s (got %s, want %s); nothing was replaced", AssetName, got, want)
	}
	old := exe + ".old"
	os.Remove(old)
	if err := os.Rename(exe, old); err != nil {
		os.Remove(tmp)
		return err
	}
	if err := os.Rename(tmp, exe); err != nil {
		os.Rename(old, exe)
		return err
	}
	return nil
}

// Cleanup removes the .old exe left by a previous update.
func Cleanup() {
	if exe, err := os.Executable(); err == nil {
		os.Remove(exe + ".old")
		os.Remove(filepath.Clean(exe + ".new"))
	}
}

// Check runs Latest+Apply when a newer version exists. Returns the new tag or "".
func Check(ctx context.Context, repo, current string) (string, error) {
	c := &http.Client{Timeout: 2 * time.Minute}
	r, err := Latest(ctx, c, repo)
	if err != nil {
		return "", err
	}
	if !Newer(r.Tag, current) {
		return "", nil
	}
	return r.Tag, Apply(ctx, c, r, repo)
}
