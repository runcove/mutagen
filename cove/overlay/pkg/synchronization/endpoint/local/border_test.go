// SPDX-License-Identifier: MIT

package local

// The border of a shared folder, as cove relies on it: whatever the VM's side
// says, nothing outside the folder is written, and what the rules leave out is
// neither read nor replaced on the computer. Upstream's code does this by
// itself; these tests notice if a later version no longer does.

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/mutagen-io/mutagen/pkg/logging"
	"github.com/mutagen-io/mutagen/pkg/synchronization"
	"github.com/mutagen-io/mutagen/pkg/synchronization/core"
)

// pair is a computer and a VM. The VM's side lies: it keeps no rule and
// announces all it has.
type pair struct {
	t                *testing.T
	laptop, vm       string
	laptopEnd, vmEnd synchronization.Endpoint
	ancestor         *core.Entry
	problems         []*core.Problem
	// conflicts are what both sides have and nobody decides: neither side changes.
	conflicts []*core.Conflict
	// between runs after both sides were looked at, before anything changes.
	between func()
}

func newPair(t *testing.T) *pair {
	t.Helper()
	t.Setenv("MUTAGEN_DATA_DIRECTORY", t.TempDir())
	p := &pair{t: t, laptop: t.TempDir(), vm: t.TempDir()}
	configuration := &synchronization.Configuration{
		WatchMode: synchronization.WatchMode_WatchModeNoWatch,
		Ignores:   []string{"/.env", "/.git/config", "/.git/index"},
	}
	open := func(root string, configuration *synchronization.Configuration, alpha bool) synchronization.Endpoint {
		endpoint, err := NewEndpoint(
			logging.NewLogger(logging.LevelDisabled, os.Stderr), root, "sync_bordertest",
			synchronization.Version_Version1, configuration, alpha,
		)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { endpoint.Shutdown() })
		return endpoint
	}
	p.laptopEnd = open(p.laptop, configuration, true)
	p.vmEnd = open(p.vm, &synchronization.Configuration{
		WatchMode: synchronization.WatchMode_WatchModeNoWatch,
		// So that it announces links of any kind.
		SymbolicLinkMode: core.SymbolicLinkMode_SymbolicLinkModePOSIXRaw,
	}, false)
	return p
}

func (p *pair) write(root, path, content string) {
	p.t.Helper()
	full := filepath.Join(root, path)
	if err := os.MkdirAll(filepath.Dir(full), 0700); err != nil {
		p.t.Fatal(err)
	} else if err := os.WriteFile(full, []byte(content), 0600); err != nil {
		p.t.Fatal(err)
	}
}

// sync runs one cycle as the controller does.
func (p *pair) sync() error {
	p.t.Helper()
	scan := func(endpoint synchronization.Endpoint) *core.Entry {
		snapshot, err, _ := endpoint.Scan(context.Background(), p.ancestor, true)
		if err != nil {
			p.t.Fatal(err)
		}
		return snapshot.Content
	}
	ancestorChanges, toLaptop, toVM, conflicts := core.Reconcile(
		p.ancestor, scan(p.laptopEnd), scan(p.vmEnd), core.SynchronizationMode_SynchronizationModeTwoWaySafe,
	)
	p.problems, p.conflicts = nil, conflicts
	if p.between != nil {
		p.between()
	}
	apply := func(target, source synchronization.Endpoint, changes []*core.Change) error {
		paths, digests := core.TransitionDependencies(changes)
		needed, signatures, receiver, err := target.Stage(paths, digests)
		if err != nil {
			return err
		}
		if len(needed) > 0 {
			if err := source.Supply(needed, signatures, receiver); err != nil {
				return err
			}
		}
		results, problems, _, err := target.Transition(context.Background(), changes)
		if err != nil {
			return err
		}
		if target == p.laptopEnd {
			p.problems = append(p.problems, problems...)
		}
		for i, change := range changes {
			ancestorChanges = append(ancestorChanges, &core.Change{Path: change.Path, New: results[i]})
		}
		return nil
	}
	if err := apply(p.laptopEnd, p.vmEnd, toLaptop); err != nil {
		return err
	} else if err := apply(p.vmEnd, p.laptopEnd, toVM); err != nil {
		return err
	}
	ancestor, err := core.Apply(p.ancestor, ancestorChanges)
	if err != nil {
		p.t.Fatal(err)
	} else if err := ancestor.EnsureValid(true); err != nil {
		p.t.Fatal(err)
	}
	p.ancestor = ancestor
	return nil
}

func (p *pair) mustSync() {
	p.t.Helper()
	if err := p.sync(); err != nil {
		p.t.Fatal(err)
	}
}

func (p *pair) mustHold(root, path, want string) {
	p.t.Helper()
	if got, err := os.ReadFile(filepath.Join(root, path)); err != nil {
		p.t.Fatal(err)
	} else if string(got) != want {
		p.t.Errorf("%s holds %q, not %q", path, got, want)
	}
}

// A file the rules leave out stays as it is on the computer, and the VM does
// not learn what is in it.
func TestBorderLeftOutIsNotReplacedOrRead(t *testing.T) {
	p := newPair(t)
	left := []string{".env", ".git/config", ".git/index"}
	for _, path := range left {
		p.write(p.laptop, path, "mine")
	}
	p.write(p.laptop, "code", "code")
	p.mustSync()
	p.mustHold(p.vm, "code", "code")
	for _, path := range left {
		if _, err := os.Lstat(filepath.Join(p.vm, path)); !os.IsNotExist(err) {
			t.Errorf("%s is in the VM: %v", path, err)
		}
		p.write(p.vm, path, "from the VM")
	}
	p.mustSync()
	if len(p.conflicts) != len(left) {
		t.Errorf("%d conflicts, not one for each of the %d files left out", len(p.conflicts), len(left))
	}
	for _, path := range left {
		p.mustHold(p.laptop, path, "mine")
	}
	// Nor does it go with its folder.
	if err := os.RemoveAll(filepath.Join(p.vm, ".git")); err != nil {
		t.Fatal(err)
	}
	p.mustSync()
	p.mustHold(p.laptop, ".git/config", "mine")
}

// Nor is a file replaced that came to be on the computer after it was looked at.
func TestBorderAFileThatAppearsIsNotReplaced(t *testing.T) {
	p := newPair(t)
	p.write(p.laptop, "code", "code")
	p.mustSync()
	p.write(p.vm, ".env", "from the VM")
	p.between = func() { p.write(p.laptop, ".env", "mine") }
	p.mustSync()
	if len(p.problems) == 0 {
		t.Error("nothing was refused")
	}
	p.mustHold(p.laptop, ".env", "mine")
}

// A folder of the project that is a link on the computer is not walked through.
func TestBorderNoWriteThroughALink(t *testing.T) {
	p := newPair(t)
	outside := t.TempDir()
	p.write(p.laptop, "sub/file", "one")
	p.mustSync()
	p.write(p.vm, "sub/file", "two")
	p.write(p.vm, "sub/new", "new")
	before := func() {
		if err := os.RemoveAll(filepath.Join(p.laptop, "sub")); err != nil {
			t.Fatal(err)
		} else if err := os.Symlink(outside, filepath.Join(p.laptop, "sub")); err != nil {
			t.Fatal(err)
		}
	}
	p.write(outside, "file", "one")
	p.between = before
	p.mustSync()
	p.mustHold(outside, "file", "one")
	if _, err := os.Lstat(filepath.Join(outside, "new")); !os.IsNotExist(err) {
		t.Errorf("a file was written outside: %v", err)
	}
	if len(p.problems) == 0 {
		t.Error("nothing was refused")
	}
}

// A single link that leads out of the folder is not made on the computer. Two
// that lead out only together are: nothing here follows them.
func TestBorderNoLinkOut(t *testing.T) {
	p := newPair(t)
	p.write(p.laptop, "file", "one")
	p.mustSync()
	for name, to := range map[string]string{"absolute": "/etc/hosts", "above": "../x", "deep": "a/../../x"} {
		if err := os.Symlink(to, filepath.Join(p.vm, name)); err != nil {
			t.Fatal(err)
		}
	}
	p.mustSync()
	if len(p.problems) != 3 {
		t.Errorf("%d of 3 links were refused", len(p.problems))
	}
	for _, name := range []string{"absolute", "above", "deep"} {
		if _, err := os.Lstat(filepath.Join(p.laptop, name)); !os.IsNotExist(err) {
			t.Errorf("%s was made: %v", name, err)
		}
	}
}
