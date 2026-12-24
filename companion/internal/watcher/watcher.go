package watcher

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime/debug"
	"strings"
	"sync"
	"time"

	"github.com/fsnotify/fsnotify"
)

// SavedVarsFile is the addon's SavedVariables file name.
const SavedVarsFile = "NavtokDiscord.lua"

// Config of a Watcher.
type Config struct {
	ScreenshotDirs []string // <client>\Screenshots
	AccountDirs    []string // <client>\WTF\Account
	// OnScreenshot gets complete screenshot files.
	OnScreenshot func(path string)
	// OnTGA is called once per TGA screenshot (unsupported format).
	OnTGA func(path string)
	// OnSavedVars gets SavedVariables files after they stopped changing for Debounce.
	OnSavedVars func(path string)
	OnError     func(error)
	// OnLog gets diagnostic lines (every file seen in a Screenshots folder).
	OnLog    func(string)
	Debounce time.Duration
	// RescanEvery: safety-net folder check interval (default 3 s).
	RescanEvery time.Duration
}

// Watcher multiplexes one fsnotify watcher over all folders.
type Watcher struct {
	cfg Config
	fs  *fsnotify.Watcher

	// what pump took from fs (see there); done stops it
	events chan fsnotify.Event
	errs   chan error
	done   chan struct{}

	mu   sync.Mutex
	seen map[string]bool // screenshot paths already handled (or present at start)

	readErrLogged bool // only touched by rescanLoop
	svTimers      map[string]*time.Timer
	// accWatched: account dirs being watched (a fresh install may not have WTF\Account yet;
	// the folder check retries). dirMod: last seen modification time per Screenshots folder.
	accWatched map[string]bool
	dirMod     map[string]time.Time
	ticks      int
	sem        chan struct{} // limits how many screenshots are decoded at the same time
}

// FullRescanEvery: every Nth folder check lists the folder even if its modification time did
// not change (the cheap checks in between only stat the folder).
const FullRescanEvery = 20

// MaxConcurrent screenshots are decoded at once: a decoded 4K image is about 20 MB, and a folder that
// receives a hundred files at once (a restore, a backlog) must not decode them all in parallel.
const MaxConcurrent = 2

// RescanEvery is the default safety-net interval: the Screenshots folders are also listed this
// often, in case a file notification was missed.
const RescanEvery = 3 * time.Second

// New creates the folders' watches. Missing Screenshots folders are created (WoW creates them
// lazily on the first screenshot, but we need a folder to watch).
func New(cfg Config) (*Watcher, error) {
	if cfg.Debounce == 0 {
		cfg.Debounce = 1500 * time.Millisecond
	}
	if cfg.RescanEvery == 0 {
		cfg.RescanEvery = RescanEvery
	}
	fw, err := fsnotify.NewWatcher()
	if err != nil {
		return nil, err
	}
	w := &Watcher{cfg: cfg, fs: fw, seen: map[string]bool{}, svTimers: map[string]*time.Timer{},
		accWatched: map[string]bool{}, dirMod: map[string]time.Time{}, sem: make(chan struct{}, MaxConcurrent),
		events: make(chan fsnotify.Event, 4096), errs: make(chan error, 16), done: make(chan struct{})}
	go w.pump()
	for _, d := range cfg.ScreenshotDirs {
		_ = os.MkdirAll(d, 0o755)
		if err := fw.Add(d); err != nil {
			fw.Close()
			return nil, err
		}
		entries, _ := os.ReadDir(d) // existing screenshots are not new
		for _, e := range entries {
			w.seen[strings.ToLower(filepath.Join(d, e.Name()))] = true
		}
	}
	for _, d := range cfg.AccountDirs {
		w.addAccountDir(d)
	}
	return w, nil
}

// pump reads fsnotify's channels from the start. On Windows Add waits for the goroutine that delivers
// events, so without a reader a file written while New adds the folders would stop NAVTOK there for good.
// (fsnotify.NewBufferedWatcher does not help: in v1.8.0 its channel has no buffer.)
func (w *Watcher) pump() {
	for {
		select {
		case <-w.done:
			return
		case ev, ok := <-w.fs.Events:
			if !ok {
				return
			}
			select {
			case w.events <- ev:
			case <-w.done:
				return
			}
		case err, ok := <-w.fs.Errors:
			if !ok {
				return
			}
			select {
			case w.errs <- err:
			default: // enough of them are waiting to be logged
			}
		}
	}
}

// addAccountDir watches WTF\Account (for new accounts) and each <account>\SavedVariables.
func (w *Watcher) addAccountDir(dir string) {
	if err := w.fs.Add(dir); err != nil {
		return
	}
	w.mu.Lock()
	w.accWatched[dir] = true
	w.mu.Unlock()
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		if e.IsDir() {
			w.addAccount(filepath.Join(dir, e.Name()))
		}
	}
}

// addAccount watches <account> (to see SavedVariables appear) and <account>\SavedVariables.
func (w *Watcher) addAccount(acc string) {
	if st, err := os.Stat(acc); err != nil || !st.IsDir() {
		return
	}
	_ = w.fs.Add(acc)
	w.addSavedVarsDir(filepath.Join(acc, "SavedVariables"))
}

func (w *Watcher) addSavedVarsDir(dir string) {
	if st, err := os.Stat(dir); err == nil && st.IsDir() {
		_ = w.fs.Add(dir)
	}
}

// SavedVarsFiles lists the current NavtokDiscord.lua files under the account dirs.
func SavedVarsFiles(accountDirs []string) []string {
	var out []string
	for _, a := range accountDirs {
		matches, _ := filepath.Glob(filepath.Join(a, "*", "SavedVariables", SavedVarsFile))
		out = append(out, matches...)
	}
	return out
}

func (w *Watcher) isAccountDir(dir string) bool {
	for _, a := range w.cfg.AccountDirs {
		if filepath.Clean(a) == filepath.Clean(dir) {
			return true
		}
	}
	return false
}

func (w *Watcher) isScreenshotDir(dir string) bool {
	for _, s := range w.cfg.ScreenshotDirs {
		if strings.EqualFold(filepath.Clean(s), filepath.Clean(dir)) {
			return true
		}
	}
	return false
}

// Run handles events until ctx is cancelled.
func (w *Watcher) Run(ctx context.Context) {
	defer w.fs.Close()
	defer close(w.done)
	defer func() {
		if r := recover(); r != nil && w.cfg.OnLog != nil {
			w.cfg.OnLog(fmt.Sprintf("watcher crashed: %v\n%s", r, debug.Stack()))
		}
	}()
	// The folder check runs on its own goroutine: it must keep working even if the
	// notification loop below were ever stuck.
	go w.rescanLoop(ctx)
	if w.cfg.OnLog != nil {
		w.cfg.OnLog(fmt.Sprintf("watcher running (%d screenshot folder(s), folder check every %s)", len(w.cfg.ScreenshotDirs), w.cfg.RescanEvery))
	}
	// This loop only reads events and never calls back into fsnotify (no Add): on Windows
	// fsnotify.Add waits for fsnotify's own goroutine, which waits for us to read the next event -
	// calling Add from here deadlocks and the watcher goes deaf.
	for {
		select {
		case <-ctx.Done():
			if w.cfg.OnLog != nil {
				w.cfg.OnLog("watcher stopped")
			}
			return
		case err := <-w.errs:
			if w.cfg.OnError != nil {
				w.cfg.OnError(err)
			}
		case ev := <-w.events:
			w.handle(ctx, ev)
		}
	}
}

func (w *Watcher) handle(ctx context.Context, ev fsnotify.Event) {
	if !ev.Has(fsnotify.Create) && !ev.Has(fsnotify.Write) && !ev.Has(fsnotify.Rename) {
		return
	}
	dir, name := filepath.Dir(ev.Name), filepath.Base(ev.Name)
	switch {
	case w.isAccountDir(dir):
		// new account folder: watch it and its SavedVariables (which may not exist yet).
		// In a separate goroutine: never call fsnotify.Add from the event loop (see Run).
		if ev.Has(fsnotify.Create) {
			go w.addAccount(ev.Name)
		}
	case strings.EqualFold(name, "SavedVariables") && w.isAccountDir(filepath.Dir(dir)):
		if ev.Has(fsnotify.Create) {
			go w.addSavedVarsDir(ev.Name)
		}
	case strings.EqualFold(name, SavedVarsFile):
		w.debounceSavedVars(ev.Name)
	case w.isScreenshotDir(dir) && IsScreenshot(name):
		w.screenshot(ctx, ev.Name)
	case w.isScreenshotDir(dir) && IsTGA(name) && w.cfg.OnTGA != nil:
		w.cfg.OnTGA(ev.Name)
	case w.isScreenshotDir(dir) && w.cfg.OnLog != nil && ev.Has(fsnotify.Create):
		w.cfg.OnLog("ignoring " + name + " in the Screenshots folder (not a .jpg/.png)")
	}
}

func (w *Watcher) rescanLoop(ctx context.Context) {
	defer func() {
		if r := recover(); r != nil && w.cfg.OnLog != nil {
			w.cfg.OnLog(fmt.Sprintf("folder check crashed: %v\n%s", r, debug.Stack()))
		}
	}()
	rescan := time.NewTicker(w.cfg.RescanEvery)
	defer rescan.Stop()
	alive := time.NewTicker(AliveEvery)
	defer alive.Stop()
	lastAlive := time.Now().Round(0) // wall clock: a monotonic clock may not count a sleep
	for {
		select {
		case <-ctx.Done():
			return
		case <-alive.C:
			if w.cfg.OnLog != nil {
				w.mu.Lock()
				n := len(w.seen)
				w.mu.Unlock()
				now := time.Now().Round(0)
				note := ""
				if gap := SleepGap(lastAlive, now, AliveEvery); gap > 0 {
					note = fmt.Sprintf(" - nothing ran for %s: the computer was probably asleep", gap.Round(time.Minute))
				}
				lastAlive = now
				w.cfg.OnLog(fmt.Sprintf("watcher alive (%d screenshots known)%s", n, note))
			}
		case <-rescan.C:
			w.ticks++
			full := w.ticks%FullRescanEvery == 0
			if full {
				w.retryAccounts()
			}
			w.rescan(ctx, full)
		}
	}
}

// retryAccounts starts watching account folders that did not exist when NAVTOK started (WoW
// installed or first logged in later). Runs on the folder-check goroutine, never the event loop.
func (w *Watcher) retryAccounts() {
	for _, d := range w.cfg.AccountDirs {
		w.mu.Lock()
		done := w.accWatched[d]
		w.mu.Unlock()
		if !done {
			if st, err := os.Stat(d); err == nil && st.IsDir() {
				w.addAccountDir(d)
				if w.cfg.OnLog != nil {
					w.cfg.OnLog("now watching " + d)
				}
			}
		}
	}
	for _, d := range w.cfg.ScreenshotDirs {
		// the Screenshots folder was deleted or never created: watch it again once it exists
		if _, err := os.Stat(d); err != nil {
			_ = os.MkdirAll(d, 0o755)
			_ = w.fs.Add(d)
		}
	}
}

// rescan lists the Screenshots folders and handles image files that no notification announced.
// Cheap checks only stat the folder and list it when its modification time changed; full checks
// always list it.
func (w *Watcher) rescan(ctx context.Context, full bool) {
	for _, d := range w.cfg.ScreenshotDirs {
		if st, err := os.Stat(d); err == nil {
			if !full && st.ModTime().Equal(w.dirMod[d]) {
				continue
			}
			w.dirMod[d] = st.ModTime()
		}
		entries, err := os.ReadDir(d)
		if err != nil {
			if w.cfg.OnLog != nil && !w.readErrLogged {
				w.readErrLogged = true
				w.cfg.OnLog("cannot read " + d + ": " + err.Error())
			}
			continue
		}
		w.forgetGone(d, entries)
		for _, e := range entries {
			if e.IsDir() || !IsScreenshot(e.Name()) {
				continue
			}
			p := filepath.Join(d, e.Name())
			w.mu.Lock()
			known := w.seen[strings.ToLower(p)]
			w.mu.Unlock()
			if !known {
				if w.cfg.OnLog != nil {
					w.cfg.OnLog("found " + e.Name() + " by folder check (no change notification)")
				}
				w.screenshot(ctx, p)
			}
		}
	}
}

// forgetGone drops screenshots of folder d that no longer exist (deleted or moved by the player or
// delete_screenshots) from the seen set, so it does not grow for as long as NAVTOK runs.
func (w *Watcher) forgetGone(d string, entries []os.DirEntry) {
	present := make(map[string]bool, len(entries))
	for _, e := range entries {
		present[strings.ToLower(e.Name())] = true
	}
	dir := strings.ToLower(filepath.Clean(d))
	var gone []string
	w.mu.Lock()
	for key := range w.seen {
		if filepath.Dir(key) == dir && !present[filepath.Base(key)] {
			gone = append(gone, key)
		}
	}
	w.mu.Unlock()
	for _, key := range gone {
		if _, err := os.Stat(filepath.Join(d, filepath.Base(key))); err == nil {
			continue // written after the listing
		}
		w.mu.Lock()
		delete(w.seen, key)
		w.mu.Unlock()
	}
}

func (w *Watcher) screenshot(ctx context.Context, path string) {
	key := strings.ToLower(path)
	w.mu.Lock()
	if w.seen[key] {
		w.mu.Unlock()
		return
	}
	w.seen[key] = true
	w.mu.Unlock()
	if w.cfg.OnLog != nil {
		w.cfg.OnLog("new screenshot " + filepath.Base(path))
	}
	go func() {
		defer func() {
			if r := recover(); r != nil && w.cfg.OnLog != nil {
				w.cfg.OnLog(fmt.Sprintf("crash while handling %s: %v\n%s", filepath.Base(path), r, debug.Stack()))
			}
		}()
		if st, err := os.Lstat(path); err != nil || !st.Mode().IsRegular() {
			return // only plain files (no links, devices or folders named like screenshots)
		}
		if err := WaitStable(ctx, path, 25*time.Millisecond, 75*time.Millisecond, 15*time.Second); err != nil {
			if w.cfg.OnError != nil && ctx.Err() == nil {
				w.cfg.OnError(errors.New(filepath.Base(path) + ": " + err.Error()))
			}
			return
		}
		select {
		case w.sem <- struct{}{}:
			defer func() { <-w.sem }()
		case <-ctx.Done():
			return
		}
		w.cfg.OnScreenshot(path)
	}()
}

func (w *Watcher) debounceSavedVars(path string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if t, ok := w.svTimers[path]; ok {
		t.Reset(w.cfg.Debounce)
		return
	}
	w.svTimers[path] = time.AfterFunc(w.cfg.Debounce, func() {
		w.mu.Lock()
		delete(w.svTimers, path)
		w.mu.Unlock()
		if _, err := os.Stat(path); err == nil && w.cfg.OnSavedVars != nil {
			w.cfg.OnSavedVars(path)
		}
	})
}

// AliveEvery is how often the watcher writes its heartbeat to the log.
const AliveEvery = 30 * time.Minute

// SleepGap returns how long the computer was probably suspended: the time between two heartbeats
// when it is clearly longer than the heartbeat interval, else 0.
func SleepGap(prev, now time.Time, every time.Duration) time.Duration {
	if d := now.Sub(prev); d > every+every/2 {
		return d
	}
	return 0
}
