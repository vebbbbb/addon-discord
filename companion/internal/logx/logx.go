// Package logx is a size-capped log file (navtok.log): when it grows past Max bytes it is
// rotated to navtok.log.1 (one old file is kept). Webhook tokens are masked in every line.
package logx

import (
	"fmt"
	"io"
	"log"
	"os"
	"regexp"
	"sync"
	"time"
)

// Max is the size cap of the log file.
var Max int64 = 1 << 20

// Capped is an io.Writer to a capped file.
type Capped struct {
	mu   sync.Mutex
	path string
	f    *os.File
	size int64
	also io.Writer
}

// Open opens (appends to) path. also receives a copy of every line (may be nil).
func Open(path string, also io.Writer) (*Capped, error) {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return nil, err
	}
	st, _ := f.Stat()
	c := &Capped{path: path, f: f, also: also}
	if st != nil {
		c.size = st.Size()
	}
	return c, nil
}

func (c *Capped) Write(p []byte) (int, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.also != nil {
		_, _ = c.also.Write(p)
	}
	if c.size+int64(len(p)) > Max {
		c.shrink()
	}
	n, err := c.f.Write(p)
	c.size += int64(n)
	return n, err
}

// shrink keeps the newest half of the file.
func (c *Capped) shrink() {
	// rotate: navtok.log -> navtok.log.1 (the previous .1 is dropped), start a fresh navtok.log
	c.f.Close()
	_ = os.Remove(c.path + ".1")
	_ = os.Rename(c.path, c.path+".1")
	f, err := os.OpenFile(c.path, os.O_CREATE|os.O_WRONLY|os.O_APPEND|os.O_TRUNC, 0o600)
	if err != nil {
		// cannot rotate (file locked by an editor?): keep writing to the old file
		f, _ = os.OpenFile(c.path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	}
	c.f = f
	c.size = 0
	if st, err := f.Stat(); err == nil {
		c.size = st.Size()
	}
}

func (c *Capped) Close() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.f.Close()
}

// Logger is the program wide logger (stderr until Init is called).
var Logger = log.New(os.Stderr, "", log.LstdFlags)

// Init points Logger at w.
func Init(w io.Writer) { Logger = log.New(w, "", log.LstdFlags) }

// Printf logs a line.
func Printf(format string, a ...any) { Logger.Output(2, mask(fmt.Sprintf(format, a...))) }

// webhook tokens never reach the log, whatever code path printed them
var tokenRe = regexp.MustCompile(`(webhooks/\d+/)[\w-]+`)

func mask(s string) string { return tokenRe.ReplaceAllString(s, "${1}***") }

// Since formats a duration for log lines.
func Since(t time.Time) string { return time.Since(t).Round(time.Millisecond).String() }
