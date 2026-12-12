package core

import (
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"net/url"
	"strings"
)

const (
	cmsBodyBytes      = 8 << 20
	cmsCategoryAll    = "全部"
	cmsUserAgent      = "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36"
	cmsEpisodeLineSep = "$$$"
	cmsEpisodeSep     = "#"
	cmsEpisodePair    = "$"
)

type cmsItem struct {
	ID        string
	Name      string
	Pic       string
	Remarks   string
	Content   string
	Category  string
	Year      string
	Area      string
	Lang      string
	Score     string
	Actor     string
	Director  string
	PlayFrom  string
	PlayURL   string
	OnlineAt  string
	PageCount int
}

type cmsPage struct {
	Page       int
	PageCount  int
	Total      int
	Categories []Category
	Items      []cmsItem
}

type cmsJSONBody struct {
	Code      any `json:"code"`
	Page      any `json:"page"`
	PageCount any `json:"pagecount"`
	Total     any `json:"total"`
	Class     []struct {
		TypeID   any    `json:"type_id"`
		TypeName string `json:"type_name"`
	} `json:"class"`
	List []struct {
		ID       any    `json:"vod_id"`
		Name     string `json:"vod_name"`
		Pic      string `json:"vod_pic"`
		Remarks  string `json:"vod_remarks"`
		Content  string `json:"vod_content"`
		Class    string `json:"vod_class"`
		TypeName string `json:"type_name"`
		Year     string `json:"vod_year"`
		Area     string `json:"vod_area"`
		Lang     string `json:"vod_lang"`
		Score    any    `json:"vod_score"`
		Actor    string `json:"vod_actor"`
		Director string `json:"vod_director"`
		PlayFrom string `json:"vod_play_from"`
		PlayURL  string `json:"vod_play_url"`
		PubDate  string `json:"vod_pubdate"`
	} `json:"list"`
}

type cmsXMLEntry struct {
	ID       string `xml:"id"`
	Name     string `xml:"name"`
	Pic      string `xml:"pic"`
	Remarks  string `xml:"note"`
	Content  string `xml:"des"`
	TypeName string `xml:"type"`
	Year     string `xml:"year"`
	Area     string `xml:"area"`
	Lang     string `xml:"lang"`
	Score    string `xml:"score"`
	Actor    string `xml:"actor"`
	Director string `xml:"director"`
	DL       struct {
		DD []struct {
			Flag  string `xml:"flag,attr"`
			Value string `xml:",chardata"`
		} `xml:"dd"`
	} `xml:"dl"`
}

type cmsXMLBody struct {
	XMLName xml.Name `xml:"rss"`
	List    struct {
		Page      int           `xml:"page,attr"`
		PageCount int           `xml:"pagecount,attr"`
		Total     int           `xml:"total,attr"`
		Videos    []cmsXMLEntry `xml:"video"`
	} `xml:"list"`
	Class struct {
		Types []struct {
			ID   string `xml:"id,attr"`
			Name string `xml:"name,attr"`
		} `xml:"ty"`
	} `xml:"class"`
}

func cmsNumeric(value any) int {
	switch raw := value.(type) {
	case nil:
		return 0
	case float64:
		return int(raw)
	case string:
		raw = strings.TrimSpace(raw)
		if raw == "" {
			return 0
		}
		number := 0
		for _, char := range raw {
			if char < '0' || char > '9' {
				break
			}
			number = number*10 + int(char-'0')
		}
		return number
	case json.Number:
		number, err := raw.Int64()
		if err != nil {
			return 0
		}
		return int(number)
	default:
		return 0
	}
}

func cmsText(value any) string {
	switch raw := value.(type) {
	case nil:
		return ""
	case string:
		return strings.TrimSpace(raw)
	case float64:
		if raw == float64(int64(raw)) {
			return fmt.Sprintf("%d", int64(raw))
		}
		return fmt.Sprintf("%v", raw)
	default:
		return strings.TrimSpace(fmt.Sprintf("%v", raw))
	}
}

func cmsCleanText(text string) string {
	text = strings.TrimSpace(text)
	if text == "" {
		return ""
	}
	var builder strings.Builder
	builder.Grow(len(text))
	inside := false
	for _, char := range text {
		switch {
		case char == '<':
			inside = true
		case char == '>':
			inside = false
		case !inside:
			builder.WriteRune(char)
		}
	}
	return strings.Join(strings.Fields(builder.String()), " ")
}

func decodeCMSPage(body []byte) (cmsPage, error) {
	trimmed := strings.TrimSpace(string(body))
	trimmed = strings.TrimPrefix(trimmed, "\ufeff")
	if trimmed == "" {
		return cmsPage{}, errors.New("接口返回为空")
	}
	if strings.HasPrefix(trimmed, "{") {
		return decodeCMSJSON([]byte(trimmed))
	}
	if strings.HasPrefix(trimmed, "<") {
		return decodeCMSXML([]byte(trimmed))
	}
	return cmsPage{}, errors.New("接口返回的不是 JSON 或 XML")
}

func decodeCMSJSON(body []byte) (cmsPage, error) {
	var raw cmsJSONBody
	if err := json.Unmarshal(body, &raw); err != nil {
		return cmsPage{}, errors.New("接口 JSON 解析失败")
	}
	page := cmsPage{Page: cmsNumeric(raw.Page), PageCount: cmsNumeric(raw.PageCount), Total: cmsNumeric(raw.Total)}
	for _, class := range raw.Class {
		id := cmsText(class.TypeID)
		if id == "" || strings.TrimSpace(class.TypeName) == "" {
			continue
		}
		page.Categories = append(page.Categories, Category{ID: id, Name: strings.TrimSpace(class.TypeName)})
	}
	for _, vod := range raw.List {
		category := strings.TrimSpace(vod.TypeName)
		if category == "" {
			category = cmsCleanText(vod.Class)
		}
		page.Items = append(page.Items, cmsItem{
			ID:       cmsText(vod.ID),
			Name:     strings.TrimSpace(vod.Name),
			Pic:      strings.TrimSpace(vod.Pic),
			Remarks:  strings.TrimSpace(vod.Remarks),
			Content:  cmsCleanText(vod.Content),
			Category: category,
			Year:     strings.TrimSpace(vod.Year),
			Area:     strings.TrimSpace(vod.Area),
			Lang:     strings.TrimSpace(vod.Lang),
			Score:    cmsText(vod.Score),
			Actor:    strings.TrimSpace(vod.Actor),
			Director: strings.TrimSpace(vod.Director),
			PlayFrom: strings.TrimSpace(vod.PlayFrom),
			PlayURL:  strings.TrimSpace(vod.PlayURL),
			OnlineAt: strings.TrimSpace(vod.PubDate),
		})
	}
	return page, nil
}

func decodeCMSXML(body []byte) (cmsPage, error) {
	var raw cmsXMLBody
	if err := xml.Unmarshal(body, &raw); err != nil {
		return cmsPage{}, errors.New("接口 XML 解析失败")
	}
	page := cmsPage{Page: raw.List.Page, PageCount: raw.List.PageCount, Total: raw.List.Total}
	for _, class := range raw.Class.Types {
		if strings.TrimSpace(class.ID) == "" || strings.TrimSpace(class.Name) == "" {
			continue
		}
		page.Categories = append(page.Categories, Category{ID: strings.TrimSpace(class.ID), Name: strings.TrimSpace(class.Name)})
	}
	for _, vod := range raw.List.Videos {
		item := cmsItem{
			ID:       strings.TrimSpace(vod.ID),
			Name:     strings.TrimSpace(vod.Name),
			Pic:      strings.TrimSpace(vod.Pic),
			Remarks:  strings.TrimSpace(vod.Remarks),
			Content:  cmsCleanText(vod.Content),
			Category: strings.TrimSpace(vod.TypeName),
			Year:     strings.TrimSpace(vod.Year),
			Area:     strings.TrimSpace(vod.Area),
			Lang:     strings.TrimSpace(vod.Lang),
			Score:    strings.TrimSpace(vod.Score),
			Actor:    strings.TrimSpace(vod.Actor),
			Director: strings.TrimSpace(vod.Director),
			OnlineAt: "",
		}
		for _, dd := range vod.DL.DD {
			if strings.TrimSpace(dd.Value) == "" {
				continue
			}
			item.PlayFrom = strings.TrimSpace(dd.Flag)
			item.PlayURL = strings.TrimSpace(dd.Value)
			break
		}
		page.Items = append(page.Items, item)
	}
	return page, nil
}

type cmsEpisode struct {
	Name string
	URL  string
}

func cmsPlayLines(playFrom, playURL string) []cmsEpisode {
	lines := strings.Split(playURL, cmsEpisodeLineSep)
	flags := strings.Split(playFrom, cmsEpisodeLineSep)
	for index, line := range lines {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		episodes := cmsEpisodesFromLine(line)
		if len(episodes) == 0 {
			continue
		}
		flag := ""
		if index < len(flags) {
			flag = strings.TrimSpace(flags[index])
		}
		for position := range episodes {
			if flag != "" {
				episodes[position].Name = cmsEpisodeTitle(episodes[position].Name, position+1, flag)
			}
		}
		return episodes
	}
	return nil
}

func cmsEpisodesFromLine(line string) []cmsEpisode {
	parts := strings.Split(line, cmsEpisodeSep)
	episodes := make([]cmsEpisode, 0, len(parts))
	for index, part := range parts {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		name := ""
		target := part
		if before, after, ok := strings.Cut(part, cmsEpisodePair); ok {
			name = strings.TrimSpace(before)
			target = strings.TrimSpace(after)
		}
		if target == "" || strings.Contains(target, " ") {
			continue
		}
		if name == "" {
			name = fmt.Sprintf("第%d集", index+1)
		}
		episodes = append(episodes, cmsEpisode{Name: name, URL: target})
	}
	return episodes
}

func cmsEpisodeTitle(name string, position int, flag string) string {
	if strings.TrimSpace(name) == "" {
		name = fmt.Sprintf("第%d集", position)
	}
	if flag == "" || strings.Contains(name, flag) {
		return name
	}
	return name + " · " + flag
}

func cmsAPI(api string, params map[string]string) string {
	api = strings.TrimSpace(api)
	if api == "" {
		return ""
	}
	values := url.Values{}
	for key, value := range params {
		if strings.TrimSpace(value) == "" {
			continue
		}
		values.Set(key, value)
	}
	query := values.Encode()
	if query == "" {
		return api
	}
	if strings.Contains(api, "?") {
		if strings.HasSuffix(api, "?") || strings.HasSuffix(api, "&") {
			return api + query
		}
		return api + "&" + query
	}
	return api + "?" + query
}

func cmsMediaURL(raw string) bool {
	lower := strings.ToLower(strings.TrimSpace(raw))
	if !strings.HasPrefix(lower, "http://") && !strings.HasPrefix(lower, "https://") {
		return false
	}
	parsed, err := url.Parse(raw)
	if err != nil {
		return false
	}
	path := strings.ToLower(parsed.Path)
	for _, suffix := range []string{".m3u8", ".mp4", ".flv", ".mkv", ".ts", ".mov", ".m4v"} {
		if strings.HasSuffix(path, suffix) {
			return true
		}
	}
	return strings.Contains(lower, "m3u8") || strings.Contains(lower, ".mp4?")
}

func cmsOrigin(api string) string {
	parsed, err := url.Parse(strings.TrimSpace(api))
	if err != nil || parsed.Host == "" {
		return ""
	}
	return parsed.Scheme + "://" + parsed.Host + "/"
}

func cmsDrama(id, source string, item cmsItem) Drama {
	drama := Drama{
		ID:       ProviderDramaID(source, item.ID),
		Source:   source,
		SourceID: item.ID,
		Title:    item.Name,
		Name:     item.Name,
		Desc:     item.Content,
		Intro:    item.Content,
		Cover:    item.Pic,
	}
	if item.Remarks != "" {
		drama.Badge = item.Remarks
	}
	if item.Category != "" {
		drama.Category = item.Category
		drama.CategoryName = item.Category
	}
	if item.Score != "" {
		drama.Score = item.Score
	}
	if item.OnlineAt != "" {
		drama.OnlineDate = item.OnlineAt
	}
	tags := make([]string, 0, 3)
	for _, value := range []string{item.Year, item.Area, item.Lang} {
		if strings.TrimSpace(value) != "" {
			tags = append(tags, strings.TrimSpace(value))
		}
	}
	if len(tags) > 0 {
		drama.Tags = tags
	}
	return drama
}

func cmsChapterID(source, sourceID string, index int) string {
	return ProviderChapterID(source, sourceID, fmt.Sprintf("E%d", index+1))
}

type cmsProvider struct {
	id   string
	site subscriptionSite
	host Host
}

func (p *cmsProvider) Descriptor() SourceDescriptor {
	descriptor, _ := registeredDescriptor(p.id)
	return descriptor
}

func (p *cmsProvider) request(ctx context.Context, params map[string]string) (cmsPage, error) {
	address := cmsAPI(p.site.API, params)
	if address == "" {
		return cmsPage{}, errors.New("站源接口地址为空")
	}
	response, err := p.host.FetchText(ctx, TextRequest{URL: address, UserAgent: cmsUserAgent})
	if err != nil {
		return cmsPage{}, err
	}
	return decodeCMSPage([]byte(response.Body))
}

func (p *cmsProvider) Categories(ctx context.Context, force bool) ([]Category, error) {
	page, err := p.request(ctx, map[string]string{"ac": "list"})
	if err == nil && len(page.Categories) > 0 {
		return p.withAll(page.Categories), nil
	}
	fallback, fallbackErr := p.request(ctx, map[string]string{"ac": "videolist", "pg": "1"})
	if fallbackErr == nil && len(fallback.Categories) > 0 {
		return p.withAll(fallback.Categories), nil
	}
	if err != nil {
		return nil, err
	}
	return p.withAll(nil), nil
}

func (p *cmsProvider) withAll(categories []Category) []Category {
	out := make([]Category, 0, len(categories)+1)
	out = append(out, Category{ID: "", Name: cmsCategoryAll})
	for _, category := range categories {
		if strings.TrimSpace(category.ID) == "" {
			continue
		}
		out = append(out, category)
	}
	if len(out) == 1 {
		return nil
	}
	return out
}

func (p *cmsProvider) CatalogPage(ctx context.Context, page int, category string) ([]Drama, bool, error) {
	if page < 1 {
		page = 1
	}
	result, err := p.request(ctx, map[string]string{
		"ac": "videolist",
		"t":  category,
		"pg": fmt.Sprintf("%d", page),
	})
	if err != nil {
		return nil, false, err
	}
	if len(result.Items) == 0 && page == 1 {
		fallback, fallbackErr := p.request(ctx, map[string]string{"ac": "list", "t": category, "pg": "1"})
		if fallbackErr == nil {
			result = fallback
		}
	}
	if len(result.Items) == 0 && page == 1 && strings.TrimSpace(category) == "" {
		if categories, categoryErr := p.Categories(ctx, false); categoryErr == nil {
			for _, option := range categories {
				if strings.TrimSpace(option.ID) == "" {
					continue
				}
				retry, retryErr := p.request(ctx, map[string]string{
					"ac": "videolist",
					"t":  option.ID,
					"pg": "1",
				})
				if retryErr == nil && len(retry.Items) > 0 {
					result = retry
					break
				}
			}
		}
	}
	dramas := make([]Drama, 0, len(result.Items))
	for _, item := range result.Items {
		if item.ID == "" || item.Name == "" {
			continue
		}
		dramas = append(dramas, cmsDrama(item.ID, p.id, item))
	}
	more := result.PageCount > page || (result.PageCount == 0 && len(dramas) > 0)
	return dramas, more, nil
}

func (p *cmsProvider) Search(ctx context.Context, page int, query string) ([]Drama, bool, error) {
	query = strings.TrimSpace(query)
	if query == "" {
		return nil, false, nil
	}
	if page < 1 {
		page = 1
	}
	params := map[string]string{"ac": "videolist", "wd": query, "pg": fmt.Sprintf("%d", page)}
	result, err := p.request(ctx, params)
	if err != nil {
		return nil, false, err
	}
	if len(result.Items) == 0 {
		fallback, fallbackErr := p.request(ctx, map[string]string{"wd": query, "pg": fmt.Sprintf("%d", page)})
		if fallbackErr == nil && len(fallback.Items) > 0 {
			result = fallback
		}
	}
	dramas := make([]Drama, 0, len(result.Items))
	for _, item := range result.Items {
		if item.ID == "" || item.Name == "" {
			continue
		}
		dramas = append(dramas, cmsDrama(item.ID, p.id, item))
	}
	more := result.PageCount > page
	return dramas, more, nil
}

func (p *cmsProvider) Detail(ctx context.Context, sourceID string) (Drama, []Chapter, error) {
	sourceID = strings.TrimSpace(sourceID)
	if sourceID == "" {
		return Drama{}, nil, errors.New("剧集标识为空")
	}
	item, err := p.detailItem(ctx, sourceID)
	if err != nil {
		return Drama{}, nil, err
	}
	episodes := cmsPlayLines(item.PlayFrom, item.PlayURL)
	if len(episodes) == 0 {
		return Drama{}, nil, errors.New("该站点没有返回可播放的剧集")
	}
	drama := cmsDrama(item.ID, p.id, item)
	drama.TotalEpisode = fmt.Sprintf("%d", len(episodes))
	chapters := make([]Chapter, 0, len(episodes))
	for index, episode := range episodes {
		chapters = append(chapters, Chapter{
			ID:             cmsChapterID(p.id, item.ID, index),
			Source:         p.id,
			Title:          episode.Name,
			VideoURL:       episode.URL,
			CurrentEpisode: json.RawMessage(fmt.Sprintf("%d", index+1)),
			Referer:        cmsOrigin(p.site.API),
		})
	}
	return drama, chapters, nil
}

func (p *cmsProvider) detailItem(ctx context.Context, sourceID string) (cmsItem, error) {
	page, err := p.request(ctx, map[string]string{"ac": "detail", "ids": sourceID})
	if err == nil {
		for _, item := range page.Items {
			if item.ID == sourceID && item.PlayURL != "" {
				return item, nil
			}
		}
		for _, item := range page.Items {
			if item.PlayURL != "" {
				return item, nil
			}
		}
	}
	fallback, fallbackErr := p.request(ctx, map[string]string{"ac": "videolist", "ids": sourceID})
	if fallbackErr == nil {
		for _, item := range fallback.Items {
			if item.ID == sourceID && item.PlayURL != "" {
				return item, nil
			}
		}
	}
	if err != nil {
		return cmsItem{}, err
	}
	return cmsItem{}, errors.New("该站点没有返回这部剧的详情")
}

func (p *cmsProvider) ResolveMedia(ctx context.Context, task Task) (ProviderMedia, error) {
	raw := strings.TrimSpace(task.Chapter.VideoURL)
	if raw == "" {
		return ProviderMedia{}, errors.New("该集缺少播放地址")
	}
	referer := cmsOrigin(p.site.API)
	if !cmsMediaURL(raw) {
		return ProviderMedia{}, errors.New("该站点返回的是网页地址，需要网页解析，本版本不支持")
	}
	return ProviderMedia{URL: raw, Referer: referer}, nil
}
