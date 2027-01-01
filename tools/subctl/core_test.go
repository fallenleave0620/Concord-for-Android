package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func coreFixture() []byte {
	var b [141]byte
	copy(b[:], []byte{127, 69, 76, 70, 2, 1, 1})
	put := binary.LittleEndian
	put.PutUint16(b[16:], 3)
	put.PutUint16(b[18:], 183)
	put.PutUint32(b[20:], 1)
	put.PutUint64(b[32:], 64)
	put.PutUint16(b[52:], 64)
	put.PutUint16(b[54:], 56)
	put.PutUint16(b[56:], 1)
	put.PutUint32(b[64:], 3)
	put.PutUint64(b[72:], 120)
	put.PutUint64(b[96:], 21)
	put.PutUint64(b[104:], 21)
	copy(b[120:], "/system/bin/linker64")
	return b[:]
}

func TestCoreRelease(t *testing.T) {
	body := coreFixture()
	hash := fmt.Sprintf("%x", sha256.Sum256(body))
	tag := "android-arm64-v0.1.1+3"
	meta := fmt.Sprintf(`{"draft":false,"prerelease":false,"tag_name":"%s","assets":[{"name":"concord-android-arm64","state":"uploaded","size":141,"digest":"sha256:%s","browser_download_url":"https://invalid.invalid/"}]}`, tag, hash)
	get := func(url string, max int64, dst io.Writer) error {
		switch url {
		case coreLatest:
			_, err := io.WriteString(dst, meta)
			return err
		case coreDownloads + "android-arm64-v0.1.1%2B3/concord-android-arm64":
			if max != 141 {
				t.Fatal(max)
			}
			_, err := dst.Write(body)
			return err
		default:
			t.Fatalf("unexpected URL %s", url)
			return nil
		}
	}
	var out bytes.Buffer
	var info coreInfo
	if runCoreCommand([]string{"core-check"}, get, &out) != nil || json.Unmarshal(out.Bytes(), &info) != nil || info != (coreInfo{tag, hash, 141}) {
		t.Fatal(out.String())
	}
	for _, pair := range [][2]string{{"draft", "other"}, {"false", "true"}, {`"prerelease":false`, `"prerelease":true`}, {tag, "module-v1.0.5"}, {tag, tag + "/bad"}, {"uploaded", "new"}, {coreBinary, "wrong"}, {hash, "invalid"}, {"141", "268435457"}, {"141", "0"}} {
		bad := strings.Replace(meta, pair[0], pair[1], 1)
		_, err := coreLatestInfo(func(_ string, _ int64, w io.Writer) error { _, err := io.WriteString(w, bad); return err })
		if err == nil {
			t.Fatal(bad)
		}
	}
	dest := filepath.Join(t.TempDir(), "core")
	args := []string{"core-fetch", tag, hash, dest}
	for _, bad := range [][]string{{"core-fetch", tag, strings.Repeat("a", 64), dest}, {"core-fetch", tag + "1", hash, dest}, {"core-fetch"}} {
		if runCoreCommand(bad, get, &out) == nil {
			t.Fatal("accepted changed release")
		}
	}
	if err := runCoreCommand(args, get, &out); err != nil {
		t.Fatal(err)
	}
	if runCoreCommand(args, get, &out) == nil {
		t.Fatal("overwritten")
	}
	if got, err := os.ReadFile(dest); err != nil || !bytes.Equal(got, body) {
		t.Fatal("invalid saved file")
	}
}

func TestCoreFetchCleanup(t *testing.T) {
	dest := filepath.Join(t.TempDir(), "core")
	for _, idx := range []int{0, 18, 120, -1, -2, -3} {
		body := coreFixture()
		if idx >= 0 {
			body[idx]++
		}
		info := coreInfo{"android-arm64-v1.0.0", fmt.Sprintf("%x", sha256.Sum256(body)), 141}
		if idx == -1 {
			info.SHA256 = strings.Repeat("0", 64)
		}
		if idx == -2 {
			info.Size++
		}
		err := coreFetch(func(_ string, _ int64, dst io.Writer) error {
			_, err := dst.Write(body)
			if idx == -3 {
				return errors.New("offline")
			}
			return err
		}, info, dest)
		if err == nil {
			t.Fatalf("accepted case %d", idx)
		}
		if _, err := os.Stat(dest); !os.IsNotExist(err) {
			t.Fatal("failed download not removed")
		}
	}
}
