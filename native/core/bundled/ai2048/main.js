const API = "https://mdaiapi.2346dv1m.work/api/v1";
// Prefer img./acfan. mirrors for covers (same path works on multiple CDNs)
const CDN = "https://acfan.ymkizv84.work/";
const CDN_FALLBACKS = [
  "https://acfan.ymkizv84.work/",
  "https://madou.ymkizv84.work/",
  "https://img.ymkizv84.work/",
  "https://cdn.ymkizv84.work/",
];
const M3U8_PROXY = "https://gwbe.jw5cqzrc.work/api/resource-pool/m3u8/decode/by/path";
const UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";

// type: home | category | drama (AI短剧 only)
const CATS = [
  { id: "latest", name: "最近更新", type: "home" },
  { id: "drama", name: "AI短剧", type: "drama" },
  { id: "27", name: "每日更新", type: "category" },
  { id: "1", name: "国产自拍", type: "category" },
  { id: "21", name: "反差母狗", type: "category" },
  { id: "4", name: "探花大神", type: "category" },
  { id: "7", name: "91大神", type: "category" },
  { id: "6", name: "麻豆原创AI", type: "category" },
  { id: "10", name: "麻豆x性吧原创", type: "category" },
  { id: "9", name: "麻豆传媒", type: "category" },
  { id: "13", name: "清纯少女", type: "category" },
  { id: "22", name: "白虎嫩妹", type: "category" },
  { id: "18", name: "白虎少女", type: "category" },
  { id: "23", name: "家庭乱伦", type: "category" },
  { id: "24", name: "熟女偷情", type: "category" },
  { id: "17", name: "媚黑母狗", type: "category" },
  { id: "14", name: "重口调教", type: "category" },
  { id: "20", name: "破解偷拍", type: "category" },
  { id: "19", name: "黑料吃瓜", type: "category" },
  { id: "15", name: "直播大秀", type: "category" },
  { id: "16", name: "网红主播", type: "category" },
  { id: "25", name: "网黄原创", type: "category" },
  { id: "2", name: "AV中文字幕", type: "category" },
  { id: "8", name: "AV无码流出", type: "category" },
  { id: "28", name: "世界杯专栏", type: "category" },
];

function headers() {
  return {
    "User-Agent": UA,
    Accept: "application/json, text/plain, */*",
    Referer: "https://2048ai.vip/",
    Origin: "https://2048ai.vip",
    "X-Visitor-Id": "guoapp-ai2048",
  };
}

function getJson(path) {
  const url = path.indexOf("http") === 0 ? path : API + path;
  const res = host.fetch({
    url: url,
    method: "GET",
    headers: headers(),
    timeoutMs: 15000,
  });
  if (res.status < 200 || res.status >= 300) {
    throw new Error("HTTP " + res.status + " " + path);
  }
  let body;
  try {
    body = JSON.parse(res.body);
  } catch (e) {
    throw new Error("非 JSON: " + path);
  }
  if (body && body.code !== 200 && body.code !== undefined) {
    throw new Error(body.message || "接口错误 " + body.code);
  }
  return body && body.data !== undefined ? body.data : body;
}

function absMedia(u) {
  if (!u) return "";
  u = String(u).trim();
  if (u.indexOf("//") === 0) u = "https:" + u;
  if (u.indexOf("http") === 0) return u;
  return "https://madou.ymkizv84.work/" + u.replace(/^\//, "");
}

/** Most video covers are XOR-obfuscated on CDN; must use site image proxy.
 *  Only plain drama covers under hr-ai/ can use direct URL. */
function coverOf(raw) {
  raw = String(raw || "").trim();
  if (!raw) return "";
  if (raw.indexOf("//") === 0) raw = "https:" + raw;
  let path = raw.replace(/^https?:\/\/[^/]+\//, "").replace(/^\//, "");
  // plain AI/drama covers
  if (/^hr-ai\//i.test(path)) {
    if (/^https?:\/\//i.test(raw)) return raw;
    return "https://madou.ymkizv84.work/" + path;
  }
  // everything else (jhimage/image/spf/spc/spb/jpd/...) goes through decrypt proxy
  if (path) {
    return API + "/image/proxy?path=" + encodeURIComponent(path) + "&size=original";
  }
  return raw;
}

/** Convert raw videoUrl (full or relative jpd/jpe/... m3u8) to playable proxy URL.
 *  Mirror site player: relative CDN keys and most m3u8 go through decode endpoint
 *  so the returned playlist has fresh signed segment URLs. */
function toPlayUrl(raw) {
  if (!raw) return "";
  raw = String(raw).trim();
  // already a decode/proxy address — keep as-is
  if (raw.indexOf("m3u8/decode/by/path") >= 0 || raw.indexOf("/m3u8/proxy") >= 0) return raw;

  let path = raw;
  // strip host to get relative path
  path = path.replace(/^https?:\/\/[^/]+\//, "");
  path = path.replace(/^\//, "");
  // drop query from path when deciding / encoding the key
  const pathNoQuery = path.split("?")[0];

  // non-playlist (mp4 etc.): absolute as-is, relative -> CDN
  if (!/\.m3u8$/i.test(pathNoQuery)) {
    return /^https?:\/\//i.test(raw) ? raw : absMedia(raw);
  }

  // short-drama preview uses API-side proxy
  if (/^short-drama-preview\//i.test(pathNoQuery)) {
    return API + "/m3u8/proxy?path=" + encodeURIComponent(pathNoQuery);
  }

  // Absolute URL that is already outside the usual jpd/jpg key space (or has
  // its own query) — use directly, same as site player.
  const absolute = /^https?:\/\//i.test(raw);
  if (absolute && (!/^(jpd|jpg)\//i.test(pathNoQuery) || raw.indexOf("?") >= 0)) {
    // still proxy common encrypted prefixes even if absolute
    if (/^(jpd|jpe|jpg|jpb|jpc|jpf|spg)\//i.test(pathNoQuery)) {
      return M3U8_PROXY + "?path=" + encodeURIComponent(pathNoQuery);
    }
    return raw;
  }

  // relative or jpd/jpg-style keys → decode endpoint (fresh signed segments)
  if (/^(jpd|jpe|jpg|jpb|jpc|jpf|spg)\//i.test(pathNoQuery) || /\.m3u8$/i.test(pathNoQuery)) {
    return M3U8_PROXY + "?path=" + encodeURIComponent(pathNoQuery);
  }
  return absMedia(raw);
}

function findCat(id) {
  id = String(id || "latest");
  for (let i = 0; i < CATS.length; i++) {
    if (CATS[i].id === id) return CATS[i];
  }
  return null;
}

function itemToDrama(raw) {
  if (!raw || raw.id == null) return null;
  const sourceId = String(raw.id);
  const ct = raw.contentType || (raw.episodeCount > 0 ? "drama" : "video");
  // prefix sourceId with type so detail can distinguish
  const key = ct + ":" + sourceId;
  const title = String(raw.title || "").trim();
  if (!title) return null;

  const drama = {
    id: host.dramaId(key),
    source: host.source,
    sourceId: key,
    title: title,
    name: title,
  };
  if (raw.coverUrl) {
    const c = coverOf(raw.coverUrl);
    if (c) drama.cover = c;
  }
  if (raw.description) {
    drama.intro = String(raw.description);
    drama.desc = String(raw.description);
  }
  const eps = Number(raw.episodeCount);
  if (eps > 0) drama.totalEpisode = eps;
  else if (ct === "video") drama.totalEpisode = 1;
  if (raw.rating != null && Number(raw.rating) > 0) drama.score = String(raw.rating);
  if (raw.viewCount != null) drama.heat = String(raw.viewCount);
  if (raw.completed === true) drama.releaseStatus = "finished";
  else if (raw.completed === false) drama.releaseStatus = "ongoing";
  if (raw.categoryName) drama.categoryName = String(raw.categoryName);
  return drama;
}

function searchApi(page, query, categoryId, contentType, sortBy) {
  page = Math.max(1, page | 0);
  let path =
    "/search?productId=1&page=" +
    page +
    "&size=24&contentType=" +
    encodeURIComponent(contentType || "all") +
    "&sortBy=" +
    encodeURIComponent(sortBy || "latest");
  if (query) path += "&q=" + encodeURIComponent(query);
  else path += "&q=";
  if (categoryId) path += "&categoryId=" + encodeURIComponent(categoryId);
  const data = getJson(path);
  const rows = (data && data.items) || [];
  const items = [];
  for (let i = 0; i < rows.length; i++) {
    const d = itemToDrama(rows[i]);
    if (d) items.push(d);
  }
  // hasMore: if we got a full page, assume more
  return { items: items, hasMore: rows.length >= 24 };
}


/** Called by the app when a cover fails to load.
 *  Drama covers under hr-ai/ are XOR-obfuscated; the app cannot decode them.
 *  Fall back to the first episode's video cover (via image/proxy, already decrypted).
 */
function coverAddress(drama, sourceId) {
  const raw = String(sourceId || (drama && drama.sourceId) || "").trim();
  let type = "video";
  let id = raw;
  const colon = raw.indexOf(":");
  if (colon > 0) {
    type = raw.slice(0, colon);
    id = raw.slice(colon + 1);
  }
  // also accept v-/d- style from older modules
  const match = /^([vd])-(\d+)$/.exec(raw);
  if (match) {
    type = match[1] === "d" ? "drama" : "video";
    id = match[2];
  }
  try {
    if (type === "video" || type === "v") {
      const data = getJson("/videos/" + encodeURIComponent(id));
      return coverOf(data && data.coverUrl);
    }
    const data = getJson("/short-dramas/" + encodeURIComponent(id) + "?productId=1");
    const eps = (data && data.episodes) || [];
    eps.sort(function (a, b) {
      return (Number(a.episodeNo) || 0) - (Number(b.episodeNo) || 0);
    });
    for (let i = 0; i < eps.length; i++) {
      if (!eps[i].videoId) continue;
      try {
        const video = getJson("/videos/" + encodeURIComponent(eps[i].videoId));
        const c = coverOf(video && video.coverUrl);
        if (c) return c;
      } catch (e) { /* try next */ }
    }
    // last resort: drama's own cover (may still be blank)
    return coverOf(data && data.coverUrl);
  } catch (e) {
    return "";
  }
}

module.exports = {
  coverAddress: coverAddress,
  validCategory: function (category) {
    if (!category || category === "" || category === "latest") return true;
    return !!findCat(category);
  },

  categories: function () {
    return CATS.map(function (c) {
      return { id: c.id, name: c.name };
    });
  },

  catalogPage: function (page, category) {
    page = Math.max(1, parseInt(page, 10) || 1);
    category = String(category || "latest");
    const cat = findCat(category);
    if (!cat && category !== "latest" && category !== "") {
      throw new Error("没有分类 " + category);
    }
    if (!cat || cat.type === "home") {
      return searchApi(page, "", null, "all", "latest");
    }
    if (cat.type === "drama") {
      return searchApi(page, "", null, "drama", "latest");
    }
    return searchApi(page, "", cat.id, "all", "latest");
  },

  search: function (page, query) {
    page = Math.max(1, parseInt(page, 10) || 1);
    query = String(query || "").trim();
    if (!query) return { items: [], hasMore: false };
    return searchApi(page, query, null, "all", "relevance");
  },

  detail: function (sourceId) {
    sourceId = String(sourceId || "").trim();
    if (!sourceId) throw new Error("剧集 ID 为空");

    let type = "video";
    let id = sourceId;
    const colon = sourceId.indexOf(":");
    if (colon > 0) {
      type = sourceId.slice(0, colon);
      id = sourceId.slice(colon + 1);
    }

    if (type === "drama") {
      const data = getJson("/short-dramas/" + encodeURIComponent(id) + "?productId=1");
      if (!data || data.id == null) throw new Error("内容不存在");
      const drama = itemToDrama({
        id: data.id,
        contentType: "drama",
        title: data.title,
        coverUrl: data.coverUrl,
        description: data.description,
        episodeCount: data.episodeCount,
        rating: data.rating,
        viewCount: data.heatCount || data.viewCount,
        completed: data.completed,
      });

      // Prefer first episode video cover: hr-ai/ drama covers are XOR-obfuscated
      try {
        const epsForCover = Array.isArray(data.episodes) ? data.episodes.slice() : [];
        epsForCover.sort(function (a, b) {
          return (Number(a.episodeNo) || 0) - (Number(b.episodeNo) || 0);
        });
        if (epsForCover.length && epsForCover[0].videoId) {
          const video = getJson("/videos/" + encodeURIComponent(epsForCover[0].videoId));
          const c = coverOf(video && video.coverUrl);
          if (c) drama.cover = c;
        }
      } catch (e) { /* keep drama cover */ }

      const chapters = [];
      const eps = Array.isArray(data.episodes) ? data.episodes : [];
      for (let i = 0; i < eps.length; i++) {
        const ep = eps[i];
        const no = Number(ep.episodeNo) || i + 1;
        chapters.push({
          id: host.chapterId(sourceId, String(no)),
          source: host.source,
          title: ep.title || "第 " + no + " 集",
          currentEpisode: no,
          // stash play url in pageUrl for resolveMedia
          videoUrl: ep.videoUrl || "",
          pageUrl: ep.videoUrl || "",
        });
      }
      if (chapters.length === 0) {
        const total = Number(data.episodeCount) || 1;
        for (let n = 1; n <= total; n++) {
          chapters.push({
            id: host.chapterId(sourceId, String(n)),
            source: host.source,
            title: "第 " + n + " 集",
            currentEpisode: n,
          });
        }
      }
      if (chapters.length && !drama.totalEpisode) drama.totalEpisode = chapters.length;
      return { drama: drama, chapters: chapters };
    }

    // single video
    const data = getJson("/videos/" + encodeURIComponent(id));
    if (!data || data.id == null) throw new Error("内容不存在");
    const drama = itemToDrama({
      id: data.id,
      contentType: "video",
      title: data.title,
      coverUrl: data.coverUrl,
      description: data.description,
      episodeCount: 1,
      rating: data.rating,
      viewCount: data.viewCount,
      categoryName: data.categoryName,
    });
    const chapters = [
      {
        id: host.chapterId(sourceId, "1"),
        source: host.source,
        title: "正片",
        currentEpisode: 1,
        videoUrl: data.videoUrl || "",
        pageUrl: data.videoUrl || "",
      },
    ];
    return { drama: drama, chapters: chapters };
  },

  resolveMedia: function (task) {
    const chapter = task && task.chapter;
    let sourceId = "";
    if (task && task.dramaId) {
      const parts = String(task.dramaId).split(":");
      // dramaId format: module:type:id  or module:id
      if (parts.length >= 3) sourceId = parts[1] + ":" + parts[2];
      else sourceId = parts[parts.length - 1];
    }
    let ep = 1;
    if (chapter) {
      if (chapter.currentEpisode != null) ep = parseInt(chapter.currentEpisode, 10) || 1;
      else if (chapter.id) {
        const p = String(chapter.id).split(":");
        ep = parseInt(p[p.length - 1], 10) || 1;
      }
    }
    if (task && task.index != null) ep = parseInt(task.index, 10) || ep;

    // Prefer raw url stored on chapter; always run through toPlayUrl at play
    // time so decode returns a freshly signed segment list (less stutter).
    if (chapter) {
      const stored = chapter.videoUrl || chapter.pageUrl || "";
      if (stored) {
        return {
          url: toPlayUrl(stored),
          referer: "https://2048ai.vip/",
          headers: { Referer: "https://2048ai.vip/", "User-Agent": UA },
        };
      }
    }

    if (!sourceId) throw new Error("缺少作品 ID");

    let type = "video";
    let id = sourceId;
    const colon = sourceId.indexOf(":");
    if (colon > 0) {
      type = sourceId.slice(0, colon);
      id = sourceId.slice(colon + 1);
    }

    if (type === "drama") {
      const data = getJson("/short-dramas/" + encodeURIComponent(id) + "?productId=1");
      const eps = (data && data.episodes) || [];
      let raw = "";
      for (let i = 0; i < eps.length; i++) {
        if (Number(eps[i].episodeNo) === ep) {
          raw = eps[i].videoUrl;
          break;
        }
      }
      if (!raw && eps[ep - 1]) raw = eps[ep - 1].videoUrl;
      if (!raw) throw new Error("未找到第 " + ep + " 集播放地址");
      return { url: toPlayUrl(raw), referer: "https://2048ai.vip/", headers: { Referer: "https://2048ai.vip/", "User-Agent": UA } };
    }

    const data = getJson("/videos/" + encodeURIComponent(id));
    if (!data || !data.videoUrl) throw new Error("未找到播放地址");
    return {
      url: toPlayUrl(data.videoUrl),
      referer: "https://2048ai.vip/",
      
    };
  },
};
