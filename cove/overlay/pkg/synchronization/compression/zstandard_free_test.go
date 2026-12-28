// SPDX-License-Identifier: MIT

package compression

import (
	"bytes"
	"errors"
	"io"
	"runtime"
	"slices"
	"strings"
	"testing"

	"github.com/klauspost/compress/zstd"
)

// What was flushed can be read while the stream stays open: Mutagen's two
// sides wait for each other's messages on one stream for as long as a session
// runs.
func TestZstandardFlush(t *testing.T) {
	reader, writer := io.Pipe()
	compressor := Algorithm_AlgorithmZstandard.Compress(writer)
	decompressor := Algorithm_AlgorithmZstandard.Decompress(reader)
	random := make([]byte, 300<<10) // more than one block
	for i, next := 0, uint64(1); i < len(random); i++ {
		next = next*6364136223846793005 + 1442695040888963407
		random[i] = byte(next >> 56)
	}
	for _, message := range [][]byte{[]byte("a"), []byte("a second one"), random, []byte("the last")} {
		failed := make(chan error, 1)
		go func() {
			_, err := compressor.Write(message)
			failed <- errors.Join(err, compressor.Flush())
		}()
		got := make([]byte, len(message))
		if _, err := io.ReadFull(decompressor, got); err != nil {
			t.Fatal(err)
		} else if err := <-failed; err != nil {
			t.Fatal(err)
		} else if !bytes.Equal(got, message) {
			t.Fatalf("a message of %d bytes came back changed", len(message))
		}
	}
	// The end arrives as an end.
	go func() { writer.CloseWithError(compressor.Close()) }()
	if n, err := decompressor.Read(make([]byte, 1)); n != 0 || err != io.EOF {
		t.Errorf("%d bytes and %v after the end", n, err)
	}
	if err := decompressor.Close(); err != nil {
		t.Error(err)
	}
}

func TestZstandardBroken(t *testing.T) {
	var whole bytes.Buffer
	compressor := Algorithm_AlgorithmZstandard.Compress(&whole)
	compressor.Write(bytes.Repeat([]byte("some text, "), 1000))
	if err := compressor.Close(); err != nil {
		t.Fatal(err)
	}
	changed := bytes.Clone(whole.Bytes())
	changed[len(changed)-1] ^= 1 // in the checksum
	for name, data := range map[string][]byte{
		"not Zstandard": []byte("this is something else altogether"),
		"cut short":     whole.Bytes()[:whole.Len()-10],
		"changed":       changed,
	} {
		if _, err := io.Copy(io.Discard, Algorithm_AlgorithmZstandard.Decompress(bytes.NewReader(data))); err == nil {
			t.Errorf("%s: no error", name)
		}
	}
}

// panics is a stream whose reading panics below the library, in the place
// where a mistake of the library's own would.
type panics struct{}

func (panics) Read([]byte) (int, error) { panic("by design") }

// A panic while a stream is read would end the daemon with all its sessions.
func TestZstandardPanicIsAnError(t *testing.T) {
	decompressor := Algorithm_AlgorithmZstandard.Decompress(panics{})
	_, first := decompressor.Read(make([]byte, 1))
	if first == nil || !strings.Contains(first.Error(), "by design") {
		t.Fatal("the panic became", first)
	}
	if _, err := decompressor.Read(make([]byte, 1)); err != first {
		t.Errorf("a read after it says %v, not %v", err, first)
	}
}

// The library up to v1.20.1 panics on this frame (GO-2026-6865; the bytes are
// from the test that came with its repair). Ours finds the mistake by itself.
func TestZstandardKnownBadFrame(t *testing.T) {
	frame := slices.Concat(
		[]byte{0x28, 0xb5, 0x2f, 0xfd, 0x00, 0x38, 0x74, 0x06, 0x00, 0x42, 0xb8, 0x32, 0x0d, 0x1a, 0x00, 0x00, 0x00, 0x90, 0xaf, 0xfa, 0xff, 0x03, 0x00, 0x80, 0xff, 0x7f},
		bytes.Repeat([]byte{0xa5, 0x94, 0x52, 0x4a, 0x29}, 37),
		[]byte{0xa5, 0x94, 0x12, 0x00, 0xad, 0x56, 0x03, 0xee, 0xff, 0xdf, 0xb3, 0x1a, 0x1c, 0x1a, 0x00, 0xe0, 0xff, 0x1f, 0x0f, 0xb1, 0x9c, 0x5a, 0xcf, 0x4d, 0xe4, 0x1d, 0x7b, 0xab, 0x99, 0x5e, 0x01, 0x51, 0xa4, 0x73, 0xd8, 0xb1, 0xf3, 0x39, 0x4b, 0x67, 0xf6, 0xab, 0x1a, 0xab, 0x1a, 0xab, 0x1a},
		bytes.Repeat([]byte{0x8c, 0x31, 0xc6, 0x18, 0x63}, 1365),
		[]byte{0x8c, 0x31},
		bytes.Repeat([]byte{0x63, 0x8c, 0x31, 0xc6, 0x18}, 1365),
		[]byte{0x63, 0x2c},
		bytes.Repeat([]byte{0x31, 0xc6, 0x18, 0x63, 0x8c}, 1365),
		[]byte{0x31, 0x46},
		bytes.Repeat([]byte{0x31, 0xc6, 0x18, 0x63, 0x8c}, 1365),
		[]byte{0x31, 0x06, 0x00},
	)
	_, err := io.Copy(io.Discard, Algorithm_AlgorithmZstandard.Decompress(bytes.NewReader(frame)))
	if err == nil {
		t.Fatal("no error")
	}
	if strings.HasPrefix(err.Error(), "broken Zstandard stream") {
		t.Error("the library panicked:", err)
	}
}

// allocated is how much memory was asked for while f ran, given back or not.
func allocated(f func()) uint64 {
	var before, after runtime.MemStats
	runtime.ReadMemStats(&before)
	f()
	runtime.ReadMemStats(&after)
	return after.TotalAlloc - before.TotalAlloc
}

// A stream that asks the reader for much memory gets an error and not the memory.
func TestZstandardTooLarge(t *testing.T) {
	var wide bytes.Buffer
	compressor, err := zstd.NewWriter(&wide, zstd.WithWindowSize(2*zstandardWindow))
	if err != nil {
		t.Fatal(err)
	}
	compressor.Write([]byte("text"))
	compressor.Flush()
	for name, data := range map[string][]byte{
		"twice our window": wide.Bytes(),
		// The format's first bytes, the frame's kind, then what it asks for.
		"a window of 2 GB":    {0x28, 0xb5, 0x2f, 0xfd, 0x00, 21 << 3, 0x01, 0x00, 0x00},
		"one piece of 1 GB":   {0x28, 0xb5, 0x2f, 0xfd, 0xa0, 0x00, 0x00, 0x00, 0x40, 0x01, 0x00, 0x00},
		"one piece of 2^62 B": {0x28, 0xb5, 0x2f, 0xfd, 0xe0, 0, 0, 0, 0, 0, 0, 0, 0x40, 0x01, 0x00, 0x00},
	} {
		var err error
		used := allocated(func() {
			_, err = io.Copy(io.Discard, Algorithm_AlgorithmZstandard.Decompress(bytes.NewReader(data)))
		})
		if !errors.Is(err, zstd.ErrWindowSizeExceeded) && !errors.Is(err, zstd.ErrDecoderSizeExceeded) {
			t.Errorf("%s: %v", name, err)
		}
		if used > 1<<20 {
			t.Errorf("%s: took %d bytes", name, used)
		}
	}
}

// However much goes through one stream, neither side keeps more than its window
// and some tables.
func TestZstandardMemory(t *testing.T) {
	reader, writer := io.Pipe()
	piece := bytes.Repeat([]byte("0123456789abcdef"), 4096)
	const pieces = 4096 // 256 MB
	used := allocated(func() {
		go func() {
			compressor := Algorithm_AlgorithmZstandard.Compress(writer)
			for range pieces {
				compressor.Write(piece)
				compressor.Flush()
			}
			writer.CloseWithError(compressor.Close())
		}()
		if n, err := io.Copy(io.Discard, Algorithm_AlgorithmZstandard.Decompress(reader)); err != nil || n != int64(pieces*len(piece)) {
			t.Errorf("%d bytes and %v", n, err)
		}
	})
	t.Logf("both sides took %d bytes", used)
	if used > 16<<20 {
		t.Errorf("both sides took %d bytes", used)
	}
}
