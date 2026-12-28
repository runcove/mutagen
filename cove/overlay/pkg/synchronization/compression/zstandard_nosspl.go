// SPDX-License-Identifier: MIT

package compression

import (
	"fmt"
	"io"

	"github.com/klauspost/compress/zstd"

	"github.com/mutagen-io/mutagen/pkg/stream"
)

// zstandardWindow is how far back a stream may refer. Both sides keep about
// this much for as long as a session runs. A stream that asks for more is
// refused before any memory is taken for it: the other side isn't trusted.
const zstandardWindow = 1 << 20

func zstandardSupportStatus() AlgorithmSupportStatus {
	return AlgorithmSupportStatusSupported
}

// compressZstandard works in the caller's goroutine and has none of its own.
func compressZstandard(compressed io.Writer) stream.WriteFlushCloser {
	compressor, err := zstd.NewWriter(compressed, zstd.WithEncoderConcurrency(1),
		zstd.WithWindowSize(zstandardWindow), zstd.WithLowerEncoderMem(true))
	if err != nil {
		panic("Zstandard compressor construction failed")
	}
	return compressor
}

// zstandardDecompressor makes an error of a panic in the library, which would
// end the whole daemon. A broken stream could bring one about up to v1.20.1
// (GO-2026-6865). The version we build with has the repair, but nobody can
// promise that it was the last such mistake.
type zstandardDecompressor struct {
	decoder *zstd.Decoder
	err     error
}

func (d *zstandardDecompressor) Read(data []byte) (n int, err error) {
	if d.err != nil {
		return 0, d.err
	}
	defer func() {
		if reason := recover(); reason != nil {
			d.err = fmt.Errorf("broken Zstandard stream: %v", reason)
			n, err = 0, d.err
		}
	}()
	return d.decoder.Read(data)
}

// Close has nothing to stop. The library's own must not be called while a read
// is still returning, and an endpoint's shutdown may do so.
func (d *zstandardDecompressor) Close() error {
	return nil
}

// decompressZstandard works in the reader's goroutine and has none of its own.
// Only so can a panic be caught.
func decompressZstandard(compressed io.Reader) io.ReadCloser {
	decoder, err := zstd.NewReader(compressed, zstd.WithDecoderConcurrency(1),
		zstd.WithDecoderMaxWindow(zstandardWindow), zstd.WithDecoderLowmem(true))
	if err != nil {
		panic("Zstandard decompressor construction failed")
	}
	return &zstandardDecompressor{decoder: decoder}
}
