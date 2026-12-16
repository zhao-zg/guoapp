package core

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
)

func mediaRequestHeaders(request *http.Request, referer string) {
	request.Header.Set("User-Agent", UserAgent)
	request.Header.Set("Referer", referer)
	request.Header.Set("Accept", "*/*")
	request.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
	request.Header.Set("Sec-Fetch-Mode", "cors")
	request.Header.Set("Sec-Fetch-Dest", "empty")
	if origin, err := url.Parse(referer); err == nil && origin.Host != "" {
		request.Header.Set("Origin", origin.Scheme+"://"+origin.Host)
	}
}

func (d *Downloader) doMediaRequest(request *http.Request) (*http.Response, error) {
	return d.doMediaRequestWithClient(request, d.client)
}

func (d *Downloader) doMediaRequestWithClient(request *http.Request, client *http.Client) (*http.Response, error) {
	mediaRequestHeaders(request, request.Header.Get("Referer"))
	verified := false
	if credentials, _ := request.Context().Value(MediaCredentialsKey{}).(*MediaCredentials); credentials != nil {
		if err := credentials.apply(request); err != nil {
			return nil, err
		}
		client = credentials.client(client)
		if credentials.Cookie == "" {
			verified = applyMediaVerifiedHeaders(request)
		}
	} else {
		verified = applyMediaVerifiedHeaders(request)
	}
	if state, _ := request.Context().Value(mediaRequestStateKey{}).(*mediaRequestState); state != nil {
		state.verified = verified
	}
	authorizer := d.mediaAuthorizer(request.URL)
	authorization := ""
	for attempt := 0; attempt < 2; attempt++ {
		if authorizer != nil {
			header, value, err := authorizer.MediaAuthorization(request.Context(), request.URL, request.Header.Get("Referer"))
			if err != nil {
				return nil, fmt.Errorf("获取播放凭证失败: %w", err)
			}
			request.Header.Set(header, value)
			authorization = header
		}
		response, err := client.Do(request)
		if err != nil {
			if shouldResetOnTransportError(request.Context(), err) {
				d.resetClientConnections(client)
			}
			return nil, err
		}
		if verified && webVerifyChallengeHeader(response) {
			address := request.URL.String()
			if response.Request != nil && response.Request.URL != nil {
				address = response.Request.URL.String()
			}
			webVerify.recordChallengeFrom(mediaSourceFromContext(request.Context()), address, true)
		}
		if authorizer != nil && attempt == 0 && (response.StatusCode == http.StatusUnauthorized || response.StatusCode == http.StatusForbidden) {
			body, readErr := io.ReadAll(io.LimitReader(response.Body, 64<<10))
			response.Body.Close()
			if readErr == nil && catalogResponseBlockReason(response, body) == "" {
				authorizer.RejectMediaAuthorization(request.URL, request.Header.Get(authorization))
				continue
			}
			response.Body = io.NopCloser(bytes.NewReader(body))
		}
		if d.limiter != nil {
			d.limiter.observeMedia(request, response)
		}
		return response, nil
	}
	return nil, errors.New("播放凭证刷新失败")
}
