package core

import (
	"strings"
	"testing"

	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/transform"
)

func TestNormalizeModuleCode(t *testing.T) {
	source := `const title = "漫画目录";`
	encoded, _, err := transform.Bytes(simplifiedchinese.GB18030.NewEncoder(), []byte(source))
	if err != nil {
		t.Fatalf("编码失败: %v", err)
	}
	if got := string(normalizeModuleCode(encoded)); got != source {
		t.Fatalf("GBK 源码未转成 UTF-8: %q", got)
	}
	if got := string(normalizeModuleCode([]byte("\xEF\xBB\xBF" + source))); got != source {
		t.Fatalf("BOM 未去掉: %q", got)
	}
	broken := []byte{0xFF, 0xFE, 0x00}
	if got := normalizeModuleCode(broken); string(got) != string(broken) {
		t.Fatalf("无法解码的源码应保持原样: %q", got)
	}
	if !strings.Contains(string(normalizeModuleCode([]byte(source))), "漫画目录") {
		t.Fatal("UTF-8 源码被改动")
	}
}
