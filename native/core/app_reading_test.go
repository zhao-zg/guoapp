package core

import (
	"errors"
	"strings"
	"testing"
)

func TestIsImagePayload(t *testing.T) {
	jpeg := append([]byte{0xFF, 0xD8, 0xFF, 0xE0}, make([]byte, 16)...)
	png := append([]byte{0x89, 'P', 'N', 'G', 0x0D, 0x0A}, make([]byte, 16)...)
	gif := append([]byte("GIF89a"), make([]byte, 16)...)
	webp := append([]byte("RIFF\x00\x00\x00\x00WEBPVP8 "), make([]byte, 12)...)
	avif := append([]byte{0, 0, 0, 0x20, 'f', 't', 'y', 'p', 'a', 'v', 'i', 'f'}, make([]byte, 12)...)
	for name, body := range map[string][]byte{"jpeg": jpeg, "png": png, "gif": gif, "webp": webp, "avif": avif} {
		if !isImagePayload(body) {
			t.Fatalf("%s 应识别为图片", name)
		}
	}
	for name, body := range map[string][]byte{
		"html":      []byte("<!DOCTYPE html><html><body>blocked</body></html>"),
		"challenge": []byte(`{"error":"challenge"}`),
		"empty":     nil,
		"short":     []byte{0xFF, 0xD8},
	} {
		if isImagePayload(body) {
			t.Fatalf("%s 不应识别为图片", name)
		}
	}
}

func TestReadingVerifyError(t *testing.T) {
	if err := readingVerifyError(nil); err != nil {
		t.Fatalf("nil 应返回 nil，得到 %v", err)
	}
	for _, message := range []string{
		"site.com HTTP 403：站点要求浏览器验证，当前请求无法通过",
		"site.com HTTP 503：Cloudflare 拒绝了当前请求",
		"站源需要人机验证，请先在「站源人机验证」里完成验证",
	} {
		err := readingVerifyError(errors.New(message))
		if err == nil || !strings.Contains(err.Error(), "人机验证") {
			t.Fatalf("%q 应转换为验证提示，得到 %v", message, err)
		}
	}
	for _, message := range []string{
		"当前网络被飘天文学拒绝访问（Cloudflare 1020），请更换网络或代理后重试",
		"站点直接拒绝当前网络的访问（1020）",
	} {
		err := readingVerifyError(errors.New(message))
		if err == nil || !strings.Contains(err.Error(), "1020") || strings.Contains(err.Error(), "人机验证") {
			t.Fatalf("%q 应转换为网络封禁提示，得到 %v", message, err)
		}
	}
	if err := readingVerifyError(errors.New("其他错误")); err == nil || err.Error() != "其他错误" {
		t.Fatalf("普通错误不应改写，得到 %v", err)
	}
}
