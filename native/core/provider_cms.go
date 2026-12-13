package core

import (
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"net/url"
	"strings"
	"sync"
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

type cmsClass struct {
	ID     string
	Name   string
	Parent string
}

type cmsPage struct {
	Page       int
	PageCount  int
	Total      int
	Classes    []cmsClass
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
		TypePid  any    `json:"type_pid"`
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
			Pid  string `xml:"pid,attr"`
		} `xml:"ty"`
	} `xml:"class"`
}

func cmsClassParent(parent string) string {
	parent = strings.TrimSpace(parent)
	if parent == "0" {
		return ""
	}
	return parent
}

func cmsCategories(classes []cmsClass) []Category {
	out := make([]Category, 0, len(classes))
	for _, class := range classes {
		out = append(out, Category{ID: class.ID, Name: class.Name})
	}
	return out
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
		name := strings.TrimSpace(class.TypeName)
		if id == "" || name == "" {
			continue
		}
		page.Classes = append(page.Classes, cmsClass{ID: id, Name: name, Parent: cmsClassParent(cmsText(class.TypePid))})
	}
	page.Categories = cmsCategories(page.Classes)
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
		id := strings.TrimSpace(class.ID)
		name := strings.TrimSpace(class.Name)
		if id == "" || name == "" {
			continue
		}
		page.Classes = append(page.Classes, cmsClass{ID: id, Name: name, Parent: cmsClassParent(class.Pid)})
	}
	page.Categories = cmsCategories(page.Classes)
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
	var picked []cmsEpisode
	pickedDirect, pickedAll := -1, false
	for index, line := range lines {
		episodes := cmsEpisodesFromLine(strings.TrimSpace(line))
		if len(episodes) == 0 {
			continue
		}
		direct := 0
		for _, episode := range episodes {
			if cmsMediaURL(episode.URL) {
				direct++
			}
		}
		all := direct == len(episodes)
		if picked != nil && (!all && pickedAll || all == pickedAll && direct <= pickedDirect) {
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
		picked, pickedDirect, pickedAll = episodes, direct, all
	}
	return picked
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

	classesMu sync.Mutex
	classes   []cmsClass

	aggMu      sync.Mutex
	aggregates map[string]*cmsAggregate
}

type cmsAggregate struct {
	ids []string

	mu     sync.Mutex
	totals map[string]int
	sizes  map[string]int
	pages  map[string]map[int][]cmsItem
}

const cmsAggregatePageSize = 20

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

func (p *cmsProvider) classList(ctx context.Context, force bool) ([]cmsClass, error) {
	p.classesMu.Lock()
	defer p.classesMu.Unlock()
	if !force && len(p.classes) > 0 {
		return p.classes, nil
	}
	page, err := p.request(ctx, map[string]string{"ac": "list"})
	if err == nil && len(page.Classes) > 0 {
		p.classes = page.Classes
		return p.classes, nil
	}
	fallback, fallbackErr := p.request(ctx, map[string]string{"ac": "videolist", "pg": "1"})
	if fallbackErr == nil && len(fallback.Classes) > 0 {
		p.classes = fallback.Classes
		return p.classes, nil
	}
	if err != nil {
		return nil, err
	}
	if fallbackErr != nil {
		return nil, fallbackErr
	}
	return nil, nil
}

func (p *cmsProvider) Categories(ctx context.Context, force bool) ([]Category, error) {
	classes, err := p.classList(ctx, force)
	if err != nil {
		return nil, err
	}
	return p.withAll(cmsCategories(classes)), nil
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

func (p *cmsProvider) aggregateFor(ctx context.Context, category string) (*cmsAggregate, error) {
	p.aggMu.Lock()
	aggregate, cached := p.aggregates[category]
	p.aggMu.Unlock()
	if cached {
		return aggregate, nil
	}
	classes, err := p.classList(ctx, false)
	if err != nil || len(classes) == 0 {
		return nil, err
	}
	known := false
	children := make([]string, 0, 4)
	for _, class := range classes {
		if class.ID == category {
			known = true
			continue
		}
		if class.Parent == category {
			children = append(children, class.ID)
		}
	}
	if !known || len(children) == 0 {
		return nil, nil
	}
	aggregate = &cmsAggregate{
		ids:    append([]string{category}, children...),
		totals: map[string]int{},
		sizes:  map[string]int{},
		pages:  map[string]map[int][]cmsItem{},
	}
	p.aggMu.Lock()
	if p.aggregates == nil {
		p.aggregates = map[string]*cmsAggregate{}
	}
	p.aggregates[category] = aggregate
	p.aggMu.Unlock()
	return aggregate, nil
}

func (agg *cmsAggregate) total() int {
	sum := 0
	for _, total := range agg.totals {
		sum += total
	}
	return sum
}

func cmsAggregateTotal(page cmsPage) int {
	if page.Total > 0 {
		return page.Total
	}
	if page.PageCount > 0 && len(page.Items) > 0 {
		return page.PageCount * len(page.Items)
	}
	return len(page.Items)
}

func (agg *cmsAggregate) measure(ctx context.Context, p *cmsProvider) error {
	missing := make([]string, 0, len(agg.ids))
	for _, id := range agg.ids {
		if _, ok := agg.totals[id]; !ok {
			missing = append(missing, id)
		}
	}
	if len(missing) == 0 {
		return nil
	}
	type cmsMeasured struct {
		id   string
		page cmsPage
		err  error
	}
	measured := make([]cmsMeasured, len(missing))
	var wait sync.WaitGroup
	for index, id := range missing {
		wait.Add(1)
		go func(index int, id string) {
			defer wait.Done()
			page, err := p.request(ctx, map[string]string{"ac": "videolist", "t": id, "pg": "1"})
			measured[index] = cmsMeasured{id: id, page: page, err: err}
		}(index, id)
	}
	wait.Wait()
	var failure error
	for _, entry := range measured {
		if entry.err != nil {
			if failure == nil {
				failure = entry.err
			}
			continue
		}
		agg.totals[entry.id] = cmsAggregateTotal(entry.page)
		agg.sizes[entry.id] = len(entry.page.Items)
		if agg.pages[entry.id] == nil {
			agg.pages[entry.id] = map[int][]cmsItem{}
		}
		agg.pages[entry.id][1] = entry.page.Items
	}
	if failure != nil && len(agg.totals) == 0 {
		return failure
	}
	return nil
}

func (agg *cmsAggregate) fetchPage(ctx context.Context, p *cmsProvider, id string, offset int) ([]cmsItem, error) {
	size := agg.sizes[id]
	if size <= 0 {
		size = cmsAggregatePageSize
	}
	number := offset/size + 1
	if items, ok := agg.pages[id][number]; ok {
		return items, nil
	}
	result, err := p.request(ctx, map[string]string{
		"ac": "videolist",
		"t":  id,
		"pg": fmt.Sprintf("%d", number),
	})
	if err != nil {
		return nil, err
	}
	if agg.pages[id] == nil {
		agg.pages[id] = map[int][]cmsItem{}
	}
	agg.pages[id][number] = result.Items
	return result.Items, nil
}

func (agg *cmsAggregate) slice(ctx context.Context, p *cmsProvider, page int) ([]cmsItem, bool, error) {
	agg.mu.Lock()
	defer agg.mu.Unlock()
	if err := agg.measure(ctx, p); err != nil {
		return nil, false, err
	}
	cursor := (page - 1) * cmsAggregatePageSize
	items := make([]cmsItem, 0, cmsAggregatePageSize)
	passed := 0
	for _, id := range agg.ids {
		total := agg.totals[id]
		start := passed
		passed += total
		offset := cursor - start
		if total <= 0 || offset >= total {
			continue
		}
		if offset < 0 {
			offset = 0
		}
		for len(items) < cmsAggregatePageSize && offset < total {
			pageItems, err := agg.fetchPage(ctx, p, id, offset)
			if err != nil {
				return nil, false, err
			}
			size := agg.sizes[id]
			if size <= 0 || len(pageItems) == 0 {
				break
			}
			inner := offset % size
			if inner >= len(pageItems) {
				break
			}
			take := len(pageItems) - inner
			if remain := cmsAggregatePageSize - len(items); take > remain {
				take = remain
			}
			items = append(items, pageItems[inner:inner+take]...)
			offset += take
		}
		if len(items) >= cmsAggregatePageSize {
			break
		}
	}
	return items, cursor+len(items) < agg.total(), nil
}

func (p *cmsProvider) aggregateCatalog(ctx context.Context, aggregate *cmsAggregate, page int) ([]Drama, bool, error) {
	items, more, err := aggregate.slice(ctx, p, page)
	if err != nil {
		return nil, false, err
	}
	dramas := make([]Drama, 0, len(items))
	seen := make(map[string]bool, len(items))
	for _, item := range items {
		if item.ID == "" || item.Name == "" || seen[item.ID] {
			continue
		}
		seen[item.ID] = true
		dramas = append(dramas, cmsDrama(item.ID, p.id, item))
	}
	return dramas, more, nil
}

func (p *cmsProvider) CatalogPage(ctx context.Context, page int, category string) ([]Drama, bool, error) {
	if page < 1 {
		page = 1
	}
	category = strings.TrimSpace(category)
	if category != "" {
		aggregate, err := p.aggregateFor(ctx, category)
		if err != nil {
			return nil, false, err
		}
		if aggregate != nil {
			return p.aggregateCatalog(ctx, aggregate, page)
		}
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
	ctx = WithSearchLane(ctx)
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
