package core

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"encoding/base64"
	"strings"
)

func nativeDecodeCover(data []byte) []byte {
	return nativeDecodeCoverWith(data, nil)
}

func nativeDecodeCoverWith(data []byte, decrypts []CoverDecrypt) []byte {
	if nativeIsCoverImage(data) {
		return data
	}
	for index := range decrypts {
		if image, ok := nativeDecodeDeclaredCover(data, &decrypts[index]); ok {
			return image
		}
	}
	if image, ok := nativeDecodeSingleByteXORCover(data); ok {
		return image
	}
	return data
}

func nativeDecodeDeclaredCover(data []byte, decrypt *CoverDecrypt) ([]byte, bool) {
	if decrypt == nil || len(data) == 0 {
		return nil, false
	}
	rule := decrypt
	if (rule.Type == "aes-cbc" || rule.Type == "aes-ecb") && rule.block == nil ||
		(rule.Type == "xor" || rule.Type == "text-xor") && len(rule.keyBytes) == 0 {
		local := *rule
		if err := prepareCoverDecrypt(&local); err != nil {
			return nil, false
		}
		rule = &local
	}
	switch rule.Type {
	case "aes-cbc":
		return nativeDecodeDeclaredAESCBC(data, rule)
	case "aes-ecb":
		return nativeDecodeDeclaredAESECB(data, rule)
	case "xor":
		return nativeDecodeDeclaredXOR(data, rule)
	case "text-xor":
		return nativeDecodeDeclaredTextXOR(data, rule)
	default:
		return nil, false
	}
}

func nativeDecodeDeclaredAESCBC(data []byte, decrypt *CoverDecrypt) ([]byte, bool) {
	if decrypt.block == nil || len(decrypt.ivBytes) != aes.BlockSize {
		return nil, false
	}
	encrypted := data
	if bytes.HasPrefix(encrypted, []byte("Salted__")) && len(encrypted) > 16 {
		encrypted = encrypted[16:]
	}
	if len(encrypted) == 0 {
		return nil, false
	}
	if decrypt.Padding == "none" && len(encrypted)%aes.BlockSize != 0 {
		return nil, false
	}
	aligned := (len(encrypted) + aes.BlockSize - 1) / aes.BlockSize * aes.BlockSize
	var probeBuf [256]byte
	probeAligned := min(aligned, len(probeBuf))
	probeSrc := min(len(encrypted), probeAligned)
	copy(probeBuf[:probeSrc], encrypted[:probeSrc])
	cipher.NewCBCDecrypter(decrypt.block, decrypt.ivBytes).CryptBlocks(probeBuf[:probeAligned], probeBuf[:probeAligned])
	probeSlice := probeBuf[:probeSrc]
	if len(encrypted) <= len(probeBuf) {
		if decrypt.Padding != "none" {
			if unpadded, err := Pkcs7Unpad(probeSlice, aes.BlockSize); err == nil {
				probeSlice = unpadded
			}
		}
		if nativeIsCoverImage(probeSlice) {
			return append([]byte(nil), probeSlice...), true
		}
		return nil, false
	}
	if !nativeIsCoverImage(probeSlice) {
		return nil, false
	}
	plain := make([]byte, aligned)
	copy(plain[:probeAligned], probeBuf[:probeAligned])
	copy(plain[probeAligned:], encrypted[probeAligned:])
	cipher.NewCBCDecrypter(decrypt.block, encrypted[probeAligned-aes.BlockSize:probeAligned]).CryptBlocks(plain[probeAligned:], plain[probeAligned:])
	plain = plain[:len(encrypted)]
	if decrypt.Padding != "none" {
		if unpadded, err := Pkcs7Unpad(plain, aes.BlockSize); err == nil {
			plain = unpadded
		}
	}
	if !nativeIsCoverImage(plain) {
		return nil, false
	}
	return plain, true
}

func nativeDecodeDeclaredAESECB(data []byte, decrypt *CoverDecrypt) ([]byte, bool) {
	if decrypt.block == nil || len(data) == 0 || len(data)%aes.BlockSize != 0 {
		return nil, false
	}
	var probeBuf [256]byte
	probeLen := min(len(probeBuf), len(data))
	for offset := 0; offset < probeLen; offset += aes.BlockSize {
		decrypt.block.Decrypt(probeBuf[offset:offset+aes.BlockSize], data[offset:offset+aes.BlockSize])
	}
	if len(data) == probeLen {
		probeSlice := probeBuf[:probeLen]
		if decrypt.Padding == "pkcs7" {
			if unpadded, err := Pkcs7Unpad(probeSlice, aes.BlockSize); err == nil {
				probeSlice = unpadded
			}
		}
		if nativeIsCoverImage(probeSlice) {
			return append([]byte(nil), probeSlice...), true
		}
		return nil, false
	}
	if !nativeIsCoverImage(probeBuf[:probeLen]) {
		return nil, false
	}
	plain := make([]byte, len(data))
	copy(plain[:probeLen], probeBuf[:probeLen])
	for offset := probeLen; offset < len(data); offset += aes.BlockSize {
		decrypt.block.Decrypt(plain[offset:offset+aes.BlockSize], data[offset:offset+aes.BlockSize])
	}
	if decrypt.Padding == "pkcs7" {
		if unpadded, err := Pkcs7Unpad(plain, aes.BlockSize); err == nil {
			plain = unpadded
		}
	}
	if !nativeIsCoverImage(plain) {
		return nil, false
	}
	return plain, true
}

func nativeDecodeDeclaredXOR(data []byte, decrypt *CoverDecrypt) ([]byte, bool) {
	key := decrypt.keyBytes
	if len(key) == 0 || len(data) == 0 {
		return nil, false
	}
	xorTotal := len(data)
	if decrypt.Limit > 0 {
		xorTotal = min(xorTotal, decrypt.Limit)
	}
	var probeBuf [256]byte
	probeLen := min(len(probeBuf), len(data))
	probeXOR := min(probeLen, xorTotal)
	for index := 0; index < probeXOR; index++ {
		probeBuf[index] = data[index] ^ key[index%len(key)]
	}
	if probeXOR < probeLen {
		copy(probeBuf[probeXOR:probeLen], data[probeXOR:probeLen])
	}
	if !nativeIsCoverImage(probeBuf[:probeLen]) {
		return nil, false
	}
	if len(data) == probeLen {
		return append([]byte(nil), probeBuf[:probeLen]...), true
	}
	plain := make([]byte, len(data))
	copy(plain[:probeLen], probeBuf[:probeLen])
	for index := probeLen; index < xorTotal; index++ {
		plain[index] = data[index] ^ key[index%len(key)]
	}
	tailStart := max(probeLen, xorTotal)
	if tailStart < len(data) {
		copy(plain[tailStart:], data[tailStart:])
	}
	return plain, true
}

func nativeDecodeDeclaredTextXOR(data []byte, decrypt *CoverDecrypt) ([]byte, bool) {
	if len(data) < 16 || len(decrypt.keyBytes) != 1 {
		return nil, false
	}
	mask := decrypt.keyBytes[0]
	for index, char := range []byte("data:") {
		if data[index]^mask != char {
			return nil, false
		}
	}
	limit := decrypt.Limit
	if limit <= 0 {
		limit = coverDecryptDefaultText
	}
	decoded := append([]byte(nil), data...)
	for index := 0; index < min(limit, len(decoded)); index++ {
		decoded[index] ^= mask
	}
	text := string(decoded)
	comma := strings.IndexByte(text, ',')
	if comma < 0 {
		return nil, false
	}
	header := strings.ToLower(text[:comma])
	if !strings.HasPrefix(header, "data:image/") || !strings.HasSuffix(header, ";base64") {
		return nil, false
	}
	payload := strings.Map(func(char rune) rune {
		switch char {
		case ' ', '\t', '\r', '\n':
			return -1
		}
		return char
	}, text[comma+1:])
	image, err := base64.StdEncoding.DecodeString(payload)
	if err != nil {
		image, err = base64.RawStdEncoding.DecodeString(payload)
	}
	if err != nil || !nativeIsCoverImage(image) {
		return nil, false
	}
	return image, true
}

func nativeDecodeSingleByteXORCover(data []byte) ([]byte, bool) {
	if len(data) <= 16 {
		return nil, false
	}
	key := data[0]
	payload := data[1:]
	var header [256]byte
	probeLen := min(len(header), len(payload))
	for index := 0; index < probeLen; index++ {
		header[index] = payload[index] ^ key
	}
	if !nativeIsCoverImage(header[:probeLen]) {
		return nil, false
	}
	plain := make([]byte, len(payload))
	copy(plain, header[:probeLen])
	for index := probeLen; index < len(payload); index++ {
		plain[index] = payload[index] ^ key
	}
	return plain, true
}

func nativeIsCoverImage(data []byte) bool {
	if isHEICImage(data) {
		return true
	}
	if bytes.HasPrefix(data, []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}) ||
		bytes.HasPrefix(data, []byte{0xff, 0xd8, 0xff}) || bytes.HasPrefix(data, []byte("GIF87a")) || bytes.HasPrefix(data, []byte("GIF89a")) {
		return true
	}
	if len(data) >= 12 && string(data[:4]) == "RIFF" && string(data[8:12]) == "WEBP" {
		return true
	}
	if len(data) >= 16 && string(data[4:8]) == "ftyp" {
		switch string(data[8:12]) {
		case "avif", "avis", "heic", "heix", "hevc", "hevx", "mif1":
			return true
		}
	}
	return false
}
