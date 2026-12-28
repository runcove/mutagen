// SPDX-License-Identifier: MIT

package hashing

import (
	"encoding/hex"
	"testing"
)

// The values without a seed that the xxHash project tests itself with
// (cli/xsum_sanity_check.c, XSUM_XXH128_testdata, v0.8.3), high half first.
func TestXXH128PublishedValues(t *testing.T) {
	data := make([]byte, 2367)
	for i, next := 0, uint64(2654435761); i < len(data); i++ {
		data[i] = byte(next >> 56)
		next *= 11400714785074694797
	}
	for length, want := range map[int]string{
		0:    "99aa06d3014798d86001c324468d497f",
		1:    "a6cd5e9392000f6ac44bdff4074eecdb",
		6:    "082afe0b8162d12a3e7039bdda43cfc6",
		12:   "6e3efd8fc7802b18061a192713f69ad9",
		24:   "0ce966e4678d37611e7044d28b1b901d",
		48:   "a002ac4e5478227ef942219aed80f67b",
		81:   "4952f58181ab00425e8bafb9f95fb803",
		222:  "337e09641b948717f1aebd597cec6b3a",
		403:  "1b6de21e332dd73dcdeb804d65c6dea4",
		512:  "18d2d110dcc9bca1617e49599013cb6b",
		2048: "f736557fd47073a5dd59e2c3a5f038e0",
		2240: "ccb134fbfa7ce49d6e73a90539cf2948",
		2367: "e89c0f6ff369b427cb37aeb9e5d361ed",
	} {
		// In two pieces, and once more after a reset.
		hasher := Algorithm_AlgorithmXXH128.Factory()()
		for range 2 {
			hasher.Reset()
			hasher.Write(data[:length/3])
			hasher.Write(data[length/3 : length])
			if got := hex.EncodeToString(hasher.Sum(nil)); got != want {
				t.Errorf("%d bytes: %s, not %s", length, got, want)
			}
		}
		if hasher.Size() != 16 {
			t.Errorf("a sum has %d bytes, not 16", hasher.Size())
		}
	}
}
