package watcher

import (
	"bytes"
	"context"
	"fmt"
	"image"
	"image/jpeg"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// A folder that suddenly holds many screenshots must not decode them all at once.
func TestScreenshotsAreHandledFewAtATime(t *testing.T) {
	dir := t.TempDir()
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, image.NewGray(image.Rect(0, 0, 16, 16)), nil); err != nil {
		t.Fatal(err)
	}
	var running, peak, done int32
	var wg sync.WaitGroup
	w := &Watcher{
		cfg: Config{OnScreenshot: func(string) {
			n := atomic.AddInt32(&running, 1)
			for {
				p := atomic.LoadInt32(&peak)
				if n <= p || atomic.CompareAndSwapInt32(&peak, p, n) {
					break
				}
			}
			time.Sleep(40 * time.Millisecond)
			atomic.AddInt32(&running, -1)
			atomic.AddInt32(&done, 1)
			wg.Done()
		}},
		seen: map[string]bool{},
		sem:  make(chan struct{}, MaxConcurrent),
	}
	const n = 10
	wg.Add(n)
	for i := 0; i < n; i++ {
		p := filepath.Join(dir, fmt.Sprintf("WoWScrnShot_010100_%06d.jpg", i))
		if err := os.WriteFile(p, buf.Bytes(), 0o644); err != nil {
			t.Fatal(err)
		}
		w.screenshot(context.Background(), p)
	}
	wg.Wait()
	if atomic.LoadInt32(&done) != n {
		t.Fatalf("handled %d of %d", done, n)
	}
	if peak > MaxConcurrent {
		t.Fatalf("%d screenshots were handled at the same time, limit %d", peak, MaxConcurrent)
	}
}
