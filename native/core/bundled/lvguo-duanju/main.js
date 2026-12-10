/*
 * 绿果短剧 · 小果站源模块 (优化版)
 * 站点：https://www.lvguodj.com
 *
 * 优化点：
 * 1. 详情页只用一个请求（直接使用详情接口自带的 episodes，按集数排序）
 * 2. 列表分页加大到 24，减少翻页
 * 3. 请求超时降到 12s，失败更快回退
 * 4. 年龄令牌继续本地缓存
 */

var BASE = 'https://www.lvguodj.com';
var UA = 'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
var PAGE_SIZE = 24;
var TOKEN_STATE = 'age-token';

var CATEGORIES = [
    { id: 'recommend', name: '推荐', query: 'sort=recommend' },
    { id: 'latest', name: '最新', query: 'sort=latest' },
    { id: 'hot', name: '最热', query: 'sort=hot' },
    { id: 'newest', name: '新上架', query: 'sort=newest' },
    { id: 'mochuang', name: '魔创', query: 'category=' + encodeURIComponent('魔创') },
    { id: 'mogai', name: '魔改', query: 'category=' + encodeURIComponent('魔改') },
    { id: 'midnight', name: '午夜', query: 'category=' + encodeURIComponent('午夜') },
    { id: 'manju', name: '漫剧', query: 'category=' + encodeURIComponent('漫剧') }
];

/* ---------------- 基础请求 ---------------- */

function request(url, headers) {
    var h = { 'User-Agent': UA, 'Referer': BASE + '/', 'Accept': 'application/json' };
    var key;
    if (headers) {
        for (key in headers) {
            if (Object.prototype.hasOwnProperty.call(headers, key)) h[key] = headers[key];
        }
    }
    var response = null;
    try {
        response = host.fetch({
            method: 'GET',
            url: url,
            headers: h,
            timeoutMs: 12000,
            followRedirects: true,
            anyStatus: true,
            limit: 4194304
        });
    } catch (e) {
        return null;
    }
    if (!response || response.status < 200 || response.status >= 300) return null;
    var text = String(response.body || '');
    if (!text) return null;
    try {
        return JSON.parse(text);
    } catch (e) {
        return null;
    }
}

function post(url, headers, body) {
    var h = { 'User-Agent': UA, 'Referer': BASE + '/', 'Content-Type': 'application/json', 'Accept': 'application/json' };
    var key;
    if (headers) {
        for (key in headers) {
            if (Object.prototype.hasOwnProperty.call(headers, key)) h[key] = headers[key];
        }
    }
    var response = null;
    try {
        response = host.fetch({
            method: 'POST',
            url: url,
            headers: h,
            body: body || '{}',
            timeoutMs: 12000,
            followRedirects: true,
            anyStatus: true,
            limit: 1048576
        });
    } catch (e) {
        return null;
    }
    if (!response || response.status < 200 || response.status >= 300) return null;
    var text = String(response.body || '');
    if (!text) return null;
    try {
        return JSON.parse(text);
    } catch (e) {
        return null;
    }
}

function categoryOf(category) {
    var id = String(category || '').replace(/^\s+|\s+$/g, '');
    if (!id) return CATEGORIES[0];
    for (var i = 0; i < CATEGORIES.length; i++) {
        if (CATEGORIES[i].id === id) return CATEGORIES[i];
    }
    return null;
}

/* ---------------- 数据转换 ---------------- */

function textOf(value) {
    if (value === null || value === undefined) return '';
    return String(value).replace(/^\s+|\s+$/g, '');
}

function intOf(value) {
    var parsed = parseInt(value, 10);
    return isNaN(parsed) ? 0 : parsed;
}

function listOf(payload) {
    if (!payload) return [];
    if (payload.data && payload.data.length !== undefined) return payload.data;
    if (payload.data && payload.data.items) return payload.data.items;
    if (payload.data && payload.data.list) return payload.data.list;
    if (payload.data && payload.data.data) return payload.data.data;
    if (payload.length !== undefined) return payload;
    return [];
}

function dramaOf(raw) {
    var sourceId = textOf(raw.id);
    var title = textOf(raw.title) || textOf(raw.name) || '短剧';
    var cover = textOf(raw.cover_url) || textOf(raw.cover) || textOf(raw.image);
    var total = intOf(raw.total_episodes) || intOf(raw.totalEpisode) || 0;
    var published = intOf(raw.episode_count) || intOf(raw.published_episodes) || 0;
    var badge = '';
    if (total > 0) {
        badge = '已更' + (published > 0 ? published : total) + '/' + total + '集';
    } else if (published > 0) {
        badge = '已更' + published + '集';
    }
    var intro = textOf(raw.description) || textOf(raw.intro) || '';
    var item = {
        id: host.dramaId(sourceId),
        source: host.source,
        sourceId: sourceId,
        title: title,
        name: title,
        desc: intro,
        intro: intro,
        cover: cover,
        coverUrl: cover,
        image: cover,
        category: textOf(raw.category),
        categoryName: textOf(raw.category),
        badge: badge
    };
    if (total > 0) {
        item.totalEpisode = total;
        item.chapterCount = total;
    }
    return item;
}

function pageOf(payload, page) {
    var items = [];
    var raw = listOf(payload);
    for (var i = 0; i < raw.length; i++) {
        if (raw[i] && raw[i].id !== undefined && raw[i].id !== null) items.push(dramaOf(raw[i]));
    }
    var total = payload ? intOf(payload.total) : 0;
    var limit = payload ? (intOf(payload.limit) || PAGE_SIZE) : PAGE_SIZE;
    var hasMore;
    if (total > 0) {
        hasMore = page * limit < total;
    } else {
        hasMore = raw.length >= limit;
    }
    return { items: items, hasMore: hasMore };
}

/* ---------------- 年龄令牌 ---------------- */

function savedToken() {
    try {
        return String(host.loadState(TOKEN_STATE) || '');
    } catch (e) {
        return '';
    }
}

function storeToken(value) {
    try {
        host.saveState(TOKEN_STATE, value);
    } catch (e) { }
}

function fetchToken() {
    var payload = post(BASE + '/api/v1/age/confirm', null, '{}');
    var token = payload && payload.data && payload.data.token ? textOf(payload.data.token) : '';
    if (token) storeToken(token);
    return token;
}

/* ---------------- 播放 ---------------- */

function playOnce(dramaId, episodeId, token) {
    if (!token) return '';
    var payload = request(
        BASE + '/api/v1/dramas/' + dramaId + '/episodes/' + episodeId + '/play-url',
        { 'X-Age-Token': token }
    );
    var url = payload && payload.data && payload.data.url ? textOf(payload.data.url) : '';
    return url.replace(/&amp;/g, '&');
}

function episodeOf(chapter) {
    var pageUrl = textOf(chapter.videoUrl) || textOf(chapter.pageUrl);
    var dramaMatch = pageUrl.match(/\/drama\/(\d+)/);
    var episodeMatch = pageUrl.match(/[?&]ep=(\d+)/);
    if (dramaMatch && episodeMatch) {
        return { dramaId: dramaMatch[1], episodeId: episodeMatch[1] };
    }
    var chapterId = textOf(chapter.id);
    var parts = chapterId.split(':');
    if (parts.length >= 3) {
        return { dramaId: parts[1], episodeId: parts[2] };
    }
    return null;
}

/* ---------------- 模块接口 ---------------- */

module.exports = {
    validCategory: function (category) {
        return categoryOf(category) !== null;
    },

    categories: function () {
        var list = [];
        for (var i = 0; i < CATEGORIES.length; i++) {
            list.push({ id: CATEGORIES[i].id, name: CATEGORIES[i].name });
        }
        return list;
    },

    catalogPage: function (page, category) {
        var current = intOf(page) || 1;
        var target = categoryOf(category);
        if (!target) throw new Error('没有这个分类：' + category);
        var url = BASE + '/api/v1/dramas?page=' + current + '&limit=' + PAGE_SIZE + '&' + target.query;
        var payload = request(url, null);
        if (!payload) throw new Error('列表加载失败，请稍后重试');
        return pageOf(payload, current);
    },

    search: function (page, query) {
        var current = intOf(page) || 1;
        var keyword = textOf(query);
        if (!keyword) return { items: [], hasMore: false };
        var url = BASE + '/api/v1/dramas?page=' + current + '&limit=' + PAGE_SIZE + '&q=' + encodeURIComponent(keyword);
        var payload = request(url, null);
        if (!payload) throw new Error('搜索失败，请稍后重试');
        return pageOf(payload, current);
    },

    detail: function (sourceId) {
        var dramaId = textOf(sourceId).replace(/^.*\//, '');
        if (!dramaId) throw new Error('剧集 ID 为空');

        // 只打一个请求，详情接口已包含完整 episodes
        var payload = request(BASE + '/api/v1/dramas/' + dramaId, null);
        var data = payload && payload.data ? payload.data : null;
        if (!data) throw new Error('详情加载失败，请稍后重试');

        var episodes = [];
        if (data.episodes && data.episodes.length) {
            episodes = data.episodes.slice();
            // 按集数升序排序（接口返回的 episodes 是乱序的）
            episodes.sort(function (a, b) {
                return intOf(a.episode_number) - intOf(b.episode_number);
            });
        } else {
            // 兜底：如果详情里没有，再单独请求一次
            episodes = listOf(request(BASE + '/api/v1/dramas/' + dramaId + '/episodes', null));
        }

        var drama = dramaOf(data);
        if (data.cast_names) drama.actors = textOf(data.cast_names);
        if (data.creator_nickname) drama.director = textOf(data.creator_nickname);
        if (intOf(data.total_episodes) > 0) drama.totalEpisode = intOf(data.total_episodes);

        var chapters = [];
        for (var i = 0; i < episodes.length; i++) {
            var episode = episodes[i];
            if (!episode || episode.id === undefined || episode.id === null) continue;
            var number = intOf(episode.episode_number) || (i + 1);
            var duration = intOf(episode.duration);
            var title = '第' + number + '集';
            if (duration > 0) {
                title += '（' + Math.floor(duration / 60) + '分' + (duration % 60 > 0 ? (duration % 60) + '秒' : '') + '）';
            }
            chapters.push({
                id: host.chapterId(dramaId, String(episode.id)),
                source: host.source,
                title: title,
                currentEpisode: number,
                videoUrl: BASE + '/drama/' + dramaId + '?ep=' + episode.id
            });
        }
        if (!chapters.length) throw new Error('这部剧还没有可播放的剧集');

        return { drama: drama, chapters: chapters };
    },

    resolveMedia: function (task) {
        var chapter = task && task.chapter ? task.chapter : {};
        var target = episodeOf(chapter);
        if (!target) throw new Error('无法识别这一集，请返回重新进入');

        var token = savedToken() || fetchToken();
        var url = playOnce(target.dramaId, target.episodeId, token);
        if (!url) {
            token = fetchToken();
            url = playOnce(target.dramaId, target.episodeId, token);
        }
        if (!url) throw new Error('播放地址获取失败，请稍后重试或换一集');

        return {
            url: url,
            referer: BASE + '/',
            credentials: {
                referer: BASE + '/',
                origin: BASE,
                userAgent: UA
            }
        };
    }
};
