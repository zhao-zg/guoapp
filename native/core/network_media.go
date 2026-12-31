package core

import (
	"context"
	"errors"
	"net/http"
	"strings"
)

func (d *Downloader) fetchMediaPlaylist(ctx context.Context, address, referer, rule string) (string, string, error) {
	if rule != "" && !pngChunkRule.MatchString(rule) {
		return "", "", errMediaTransform
	}
	if !IsProviderHTTPMediaURL(address) {
		return "", "", errors.New("播放列表地址无效")
	}
	state := &mediaRequestState{}
	requestCtx := context.WithValue(ctx, mediaRequestStateKey{}, state)
	request, err := http.NewRequestWithContext(requestCtx, http.MethodGet, address, nil)
	if err != nil {
		return "", "", err
	}
	request.Header.Set("Referer", referer)
	response, err := d.doMediaRequest(request)
	if err != nil {
		return "", "", err
	}
	defer response.Body.Close()
	body, err := readMediaBody(response.Body, response.ContentLength, 4<<20)
	if err != nil {
		return "", "", errors.New("播放列表过大或读取失败")
	}
	if webVerifyChallengeHeader(response) || webVerifyChallengeBody(body) {
		webVerify.recordChallengeFrom(mediaSourceFromContext(ctx), address, state.verified)
	}
	if response.StatusCode != http.StatusOK || catalogResponseBlockReason(response, body) != "" {
		return "", "", d.catalogResponseError(request, response, body)
	}
	if rule != "" {
		body, err = decodeHLS(ctx, body, rule, true, hlsPlaylistLimit)
		if err != nil {
			return "", "", err
		}
	}
	text := strings.TrimSpace(strings.TrimPrefix(string(body), "\ufeff"))
	if !strings.HasPrefix(text, "#EXTM3U") {
		return "", "", &PlaylistError{Body: body}
	}
	finalURL := address
	if response.Request != nil && response.Request.URL != nil {
		finalURL = response.Request.URL.String()
	}
	return text, finalURL, nil
}
