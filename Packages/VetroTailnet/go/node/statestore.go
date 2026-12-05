package node

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sync"

	"tailscale.com/atomicfile"
	"tailscale.com/ipn"
)

const (
	stateFileName   = "vetro-node.state"
	stateFileHeader = "VTS1"
)

var ErrStateUnreadable = errors.New("node: the state file does not open with this key")

type sealedStateStore struct {
	path string
	aead cipher.AEAD

	mu    sync.Mutex
	state map[ipn.StateKey][]byte
}

func openSealedStateStore(dir string, key [32]byte) (*sealedStateStore, error) {
	block, err := aes.NewCipher(key[:])
	if err != nil {
		return nil, err
	}
	aead, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	s := &sealedStateStore{
		path:  filepath.Join(dir, stateFileName),
		aead:  aead,
		state: map[ipn.StateKey][]byte{},
	}
	sealed, err := os.ReadFile(s.path)
	switch {
	case errors.Is(err, fs.ErrNotExist):
		return s, nil
	case err != nil:
		return nil, err
	}
	plain, err := s.open(sealed)
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(plain, &s.state); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrStateUnreadable, err)
	}
	return s, nil
}

func (s *sealedStateStore) open(sealed []byte) ([]byte, error) {
	headerLen, nonceLen := len(stateFileHeader), s.aead.NonceSize()
	if len(sealed) < headerLen+nonceLen || string(sealed[:headerLen]) != stateFileHeader {
		return nil, ErrStateUnreadable
	}
	nonce := sealed[headerLen : headerLen+nonceLen]
	plain, err := s.aead.Open(nil, nonce, sealed[headerLen+nonceLen:], sealed[:headerLen])
	if err != nil {
		return nil, ErrStateUnreadable
	}
	return plain, nil
}

func (s *sealedStateStore) ReadState(id ipn.StateKey) ([]byte, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	v, ok := s.state[id]
	if !ok {
		return nil, ipn.ErrStateNotExist
	}
	return bytes.Clone(v), nil
}

func (s *sealedStateStore) WriteState(id ipn.StateKey, bs []byte) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if bs == nil {
		delete(s.state, id)
	} else {
		s.state[id] = bytes.Clone(bs)
	}
	plain, err := json.Marshal(s.state)
	if err != nil {
		return err
	}
	nonce := make([]byte, s.aead.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return err
	}
	sealed := append([]byte(stateFileHeader), nonce...)
	sealed = s.aead.Seal(sealed, nonce, plain, []byte(stateFileHeader))
	return atomicfile.WriteFile(s.path, sealed, 0o600)
}
