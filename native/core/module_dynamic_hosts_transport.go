package core

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
)

func withPublicNetworkOnly(ctx context.Context) context.Context {
	if publicNetworkState(ctx) != nil {
		return ctx
	}
	return context.WithValue(ctx, publicNetworkOnlyKey{}, &publicNetworkGuard{})
}

func publicNetworkState(ctx context.Context) *publicNetworkGuard {
	if ctx == nil {
		return nil
	}
	guard, _ := ctx.Value(publicNetworkOnlyKey{}).(*publicNetworkGuard)
	return guard
}

func requiresPublicNetworkOnly(ctx context.Context) bool {
	return publicNetworkState(ctx) != nil
}

func proxyDialAddress(proxyURL *url.URL) string {
	if proxyURL == nil || proxyURL.Hostname() == "" {
		return ""
	}
	port := proxyURL.Port()
	if port == "" {
		switch strings.ToLower(proxyURL.Scheme) {
		case "https":
			port = "443"
		case "socks5", "socks5h":
			port = "1080"
		default:
			port = "80"
		}
	}
	return net.JoinHostPort(proxyURL.Hostname(), port)
}

func withRedirectValidator(ctx context.Context, validator func(*http.Request, []*http.Request) error) context.Context {
	return context.WithValue(ctx, redirectValidatorKey{}, validator)
}

func redirectValidatorFromContext(ctx context.Context) func(*http.Request, []*http.Request) error {
	if ctx == nil {
		return nil
	}
	validator, _ := ctx.Value(redirectValidatorKey{}).(func(*http.Request, []*http.Request) error)
	return validator
}

func stripSensitiveCrossHostHeaders(next *http.Request, via []*http.Request) {
	if len(via) == 0 || next == nil || next.URL == nil || via[0].URL == nil {
		return
	}
	if strings.EqualFold(next.URL.Host, via[0].URL.Host) {
		return
	}
	for _, header := range sensitiveRedirectHeaders {
		next.Header.Del(header)
	}
}

func wrapPublicSafeProxy(proxy func(*http.Request) (*url.URL, error)) func(*http.Request) (*url.URL, error) {
	if proxy == nil {
		return nil
	}
	return func(request *http.Request) (*url.URL, error) {
		proxyURL, err := proxy(request)
		if err != nil {
			return nil, err
		}
		if guard := publicNetworkState(request.Context()); guard != nil && proxyURL != nil {
			if _, hostErr := normalizeDynamicHost(request.URL.Hostname()); hostErr != nil {
				return nil, hostErr
			}
			guard.allowProxy(proxyDialAddress(proxyURL))
		}
		return proxyURL, nil
	}
}

func dialPublicSafeContext(base func(context.Context, string, string) (net.Conn, error)) func(context.Context, string, string) (net.Conn, error) {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		guard := publicNetworkState(ctx)
		if guard == nil || guard.isAllowedProxy(address) {
			return base(ctx, network, address)
		}
		host, port, err := net.SplitHostPort(address)
		if err != nil {
			return nil, errors.New("目标地址无效")
		}
		if addr, err := netip.ParseAddr(host); err == nil {
			if err := validatePublicAddr(addr); err != nil {
				return nil, fmt.Errorf("拒绝连接%w", err)
			}
			return base(ctx, network, net.JoinHostPort(addr.Unmap().String(), port))
		}
		resolved, err := net.DefaultResolver.LookupNetIP(ctx, "ip", host)
		if err != nil {
			return nil, err
		}
		if len(resolved) == 0 {
			return nil, fmt.Errorf("域名 %s 没有可用的公网地址", host)
		}
		valid := make([]netip.Addr, 0, len(resolved))
		for _, addr := range resolved {
			if err := validatePublicAddr(addr); err != nil {
				return nil, fmt.Errorf("域名 %s 解析到%w", host, err)
			}
			valid = append(valid, addr.Unmap())
		}
		var lastErr error
		for _, addr := range valid {
			conn, dialErr := base(ctx, network, net.JoinHostPort(addr.String(), port))
			if dialErr == nil {
				return conn, nil
			}
			lastErr = dialErr
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
		}
		return nil, lastErr
	}
}
