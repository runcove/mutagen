// SPDX-License-Identifier: MIT

package sync

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/mutagen-io/mutagen/pkg/synchronization"
	"github.com/mutagen-io/mutagen/pkg/synchronization/compression"
	"github.com/mutagen-io/mutagen/pkg/synchronization/hashing"
)

// Whoever asks for nothing gets what upstream gives them.
func TestFreeMethodsAreNotTheDefault(t *testing.T) {
	if got := synchronization.DefaultVersion.DefaultHashingAlgorithm(); got != hashing.Algorithm_AlgorithmSHA1 {
		t.Error("the default hash is", got)
	}
	if got := synchronization.DefaultVersion.DefaultCompressionAlgorithm(); got != compression.Algorithm_AlgorithmDeflate {
		t.Error("the default compression is", got)
	}
}

// The program from build/ keeps two folders the same with both methods. Mutagen
// compresses only what goes to another computer, so the second folder is behind
// an `ssh` made up here, which starts the other half on this one.
func TestFreeMethodsKeepFoldersTheSame(t *testing.T) {
	program, err := filepath.Abs("../../../build/mutagen")
	if err != nil {
		t.Fatal(err)
	}
	top, err := os.MkdirTemp("", "f") // short: the daemon's socket is in there
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(top) })
	path := func(parts ...string) string { return filepath.Join(append([]string{top}, parts...)...) }
	write := func(path, content string, mode os.FileMode) {
		if err := os.WriteFile(path, []byte(content), mode); err != nil {
			t.Fatal(err)
		}
	}
	for _, name := range []string{"bin", "home", "here", "there"} {
		if err := os.Mkdir(path(name), 0700); err != nil {
			t.Fatal(err)
		}
	}
	// Their last argument is the command, or <host>:<file in the home folder>.
	write(path("bin", "ssh"), "#!/bin/sh\nfor last; do :; done\nunset MUTAGEN_DATA_DIRECTORY\nexport HOME='"+path("home")+"'\ncd \"$HOME\" && exec sh -c \"$last\"\n", 0700)
	write(path("bin", "scp"), "#!/bin/sh\nfor last; do from=$to to=$last; done\nexec cp \"$from\" '"+path("home")+"'/\"${to#*:}\"\n", 0700)
	t.Setenv("MUTAGEN_SSH_PATH", path("bin"))
	t.Setenv("MUTAGEN_DATA_DIRECTORY", path("data"))
	mutagen := func(arguments ...string) string {
		t.Helper()
		said, err := exec.Command(program, arguments...).CombinedOutput()
		if err != nil {
			t.Fatalf("mutagen %s: %v: %s", strings.Join(arguments, " "), err, said)
		}
		return string(said)
	}
	arrives := func(path, content string) {
		t.Helper()
		for range 600 {
			if got, err := os.ReadFile(path); err == nil && string(got) == content {
				return
			}
			time.Sleep(100 * time.Millisecond)
		}
		t.Fatalf("%s did not arrive: %s", path, mutagen("sync", "list", "--long"))
	}

	write(path("here", "file"), "before", 0600)
	mutagen("daemon", "start")
	t.Cleanup(func() { exec.Command(program, "daemon", "stop").Run() })
	mutagen("sync", "create", "--no-global-configuration", "--hash", "xxh128", "--compression", "zstandard", path("here"), "other:"+path("there"))
	arrives(path("there", "file"), "before")
	write(path("here", "file"), "changed here", 0600)
	arrives(path("there", "file"), "changed here")
	write(path("there", "file"), "changed there", 0600)
	arrives(path("here", "file"), "changed there")
	for _, line := range []string{"Hashing algorithm: XXH128\n", "Compression: Zstandard\n"} {
		if said := mutagen("sync", "list", "--long"); !strings.Contains(said, line) {
			t.Errorf("the session does not say %q: %s", line, said)
		}
	}
}
