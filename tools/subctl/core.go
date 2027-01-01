package main

import (
	"bytes"
	"crypto/sha256"
	"debug/elf"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"regexp"
	"strings"
)

const (
	coreLatest    = "https://api.github.com/repos/fallenleave0620/Concord-for-Android/releases/latest"
	coreDownloads = "https://github.com/fallenleave0620/Concord-for-Android/releases/download/"
	coreBinary    = "concord-android-arm64"
	coreMaxSize   = 256 << 20
)

var coreTag = regexp.MustCompile(`^android-arm64-v[0-9]+[.][0-9]+[.][0-9]+([+.-][0-9A-Za-z.-]+)?$`)
var coreHash = regexp.MustCompile(`^[0-9a-f]{64}$`)

type coreInfo struct {
	Tag    string `json:"tag"`
	SHA256 string `json:"sha256"`
	Size   int64  `json:"size"`
}

type coreGetter func(url string, max int64, dst io.Writer) error

// Use device curl for Android DNS and trust roots. Only the asset request
// can redirect (GitHub uses expiring signed HTTPS URLs); never log stderr.
func coreCurl(url string, max int64, dst io.Writer) error {
	args := []string{"-q", "-fsS", "--globoff", "--proto", "=https", "--connect-timeout", "10", "--max-filesize", fmt.Sprint(max), "-A", "Concord-for-Android"}
	if url == coreLatest {
		args = append(args, "--max-time", "20", "-H", "Accept: application/vnd.github+json")
	} else {
		args = append(args, "-L", "--max-redirs", "3", "--proto-redir", "=https", "--max-time", "180")
	}
	cmd := exec.Command("curl", append(args, url)...)
	pipe, err := cmd.StdoutPipe()
	if err != nil || cmd.Start() != nil {
		return errors.New("需要支持 HTTPS 的 curl")
	}
	n, err := io.Copy(dst, io.LimitReader(pipe, max+1))
	pipe.Close()
	if cmd.Wait() != nil || err != nil || n > max {
		return errors.New("获取 GitHub 正式版失败，请检查网络、限流和存储空间")
	}
	return nil
}

func coreLatestInfo(get coreGetter) (coreInfo, error) {
	var buf bytes.Buffer
	if err := get(coreLatest, 2<<20, &buf); err != nil {
		return coreInfo{}, err
	}
	var release struct {
		Tag               string `json:"tag_name"`
		Draft, Prerelease *bool
		Assets            []struct {
			Name, State, Digest string
			Size                int64
		}
	}
	invalid := errors.New("未找到带 SHA-256 的 Android arm64 正式版")
	if json.Unmarshal(buf.Bytes(), &release) != nil || release.Draft == nil || *release.Draft || release.Prerelease == nil || *release.Prerelease || len(release.Tag) > 128 || !coreTag.MatchString(release.Tag) {
		return coreInfo{}, invalid
	}
	var info coreInfo
	for _, a := range release.Assets {
		if a.Name != coreBinary {
			continue
		}
		hash, ok := strings.CutPrefix(a.Digest, "sha256:")
		if info.Tag != "" || a.State != "uploaded" || !ok || !coreHash.MatchString(hash) || a.Size <= 0 || a.Size > coreMaxSize {
			return coreInfo{}, invalid
		}
		info = coreInfo{release.Tag, hash, a.Size}
	}
	if info.Tag == "" {
		return coreInfo{}, invalid
	}
	return info, nil
}

func isAndroidCore(f *os.File) bool {
	bin, err := elf.NewFile(f)
	if err != nil {
		return false
	}
	defer bin.Close()
	if bin.Class != elf.ELFCLASS64 || bin.Data != elf.ELFDATA2LSB || bin.Machine != elf.EM_AARCH64 || bin.Type != elf.ET_DYN {
		return false
	}
	const linker = "/system/bin/linker64\x00"
	for _, p := range bin.Progs {
		if p.Type == elf.PT_INTERP {
			var b [len(linker)]byte
			_, err := io.ReadFull(p.Open(), b[:])
			return p.Filesz == uint64(len(b)) && err == nil && string(b[:]) == linker
		}
	}
	return false
}

func coreFetch(get coreGetter, info coreInfo, dest string) error {
	f, err := os.OpenFile(dest, os.O_CREATE|os.O_EXCL|os.O_RDWR, 0600)
	if err != nil {
		return errors.New("无法新建核心暂存文件")
	}
	ok := false
	defer func() {
		if !ok {
			f.Close()
			os.Remove(dest)
		}
	}()
	h := sha256.New()
	url := coreDownloads + strings.ReplaceAll(info.Tag, "+", "%2B") + "/" + coreBinary
	if err := get(url, info.Size, io.MultiWriter(f, h)); err != nil {
		return err
	}
	st, err := f.Stat()
	if err != nil || st.Size() != info.Size || hex.EncodeToString(h.Sum(nil)) != info.SHA256 || !isAndroidCore(f) {
		return errors.New("核心大小、SHA-256 或 Android arm64 格式校验失败")
	}
	if f.Sync() != nil || f.Close() != nil {
		return errors.New("核心写入失败")
	}
	ok = true
	return nil
}

func coreCommand(args []string) error { return runCoreCommand(args, coreCurl, os.Stdout) }

func runCoreCommand(args []string, get coreGetter, out io.Writer) error {
	check := len(args) == 1 && args[0] == "core-check"
	if !check && !(len(args) == 4 && args[0] == "core-fetch" && coreTag.MatchString(args[1]) && coreHash.MatchString(args[2]) && args[3] != "") {
		return errors.New("无效的核心更新参数")
	}
	info, err := coreLatestInfo(get)
	if err != nil {
		return err
	}
	if check {
		return json.NewEncoder(out).Encode(info)
	}
	if info.Tag != args[1] || info.SHA256 != args[2] {
		return errors.New("正式版已变化，请重新检查并确认")
	}
	return coreFetch(get, info, args[3])
}
