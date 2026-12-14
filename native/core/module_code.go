package core

import (
	"bytes"
	"unicode/utf8"

	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/transform"
)

var moduleCodeBOM = []byte{0xEF, 0xBB, 0xBF}

func normalizeModuleCode(code []byte) []byte {
	code = bytes.TrimPrefix(code, moduleCodeBOM)
	if utf8.Valid(code) {
		return code
	}
	decoded, _, err := transform.Bytes(simplifiedchinese.GB18030.NewDecoder(), code)
	if err != nil || !utf8.Valid(decoded) || bytes.ContainsRune(decoded, utf8.RuneError) {
		return code
	}
	return decoded
}
