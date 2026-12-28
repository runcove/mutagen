// SPDX-License-Identifier: MIT

package hashing

import (
	"hash"

	"github.com/zeebo/xxh3"
)

func xxh128SupportStatus() AlgorithmSupportStatus {
	return AlgorithmSupportStatusSupported
}

// newXXH128Factory gives hashers whose sum is XXH128's 16 canonical
// (big-endian) bytes.
func newXXH128Factory() func() hash.Hash {
	return func() hash.Hash { return xxh3.New128() }
}
