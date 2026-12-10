// 禁漫天堂 18mh.net — guoapp JS 模块（视频部分）
//
// 源站：https://18mh.net
//   视频栏目 /mv/all[/<分类>][/page/N]，每页 20 条；搜索 /mv/search/<关键词>[/page/N]；
//   详情 /mv/detail/<id>，页内嵌 const _detail_ = {...} JSON，view_url 是带时效 token 的
//   /media/m3u8 代理地址（直指 xv.imkrq.com 的 m3u8，AES-128 加密分片），每次播放都重新
//   取详情页刷新 token，不缓存播放地址。
//
// 范围说明：只做视频。漫画 / 小说在站里是图片 / 文字章节，而 guoapp 模块运行时的分集
//   （Chapter）只有 videoUrl / pageUrl / mediaType（audio），没有图片列表字段，
//   模块做不了漫画阅读；小说同理。本模块不导出漫画、小说分类。

const ORIGIN = "https://18mh.net";
const UA = "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Mobile Safari/537.36";
const FALLBACK_CATEGORIES = [
  { id: "aidj", name: "AI短剧" },
  { id: "gcsp", name: "国产视频" },
  { id: "rbav", name: "日本AV" },
  { id: "hdm", name: "H动漫" },
  { id: "tp", name: "偷拍摄像" },
  { id: "cyll", name: "次元萝莉" },
  { id: "gccm", name: "国产传媒" },
  { id: "zbfl", name: "主播福利" },
  { id: "cgbl", name: "吃瓜爆料" },
  { id: "wmlc", name: "无码流出" },
  { id: "gqav", name: "高清AV" },
  { id: "trrb", name: "同人热播" },
  { id: "3ddm", name: "3D动漫" },
];

let cachedCategories = null;

// ---------- 通用工具 ----------

function mhText(value, max) {
  return String(value || "").replace(/\s+/g, " ").trim().slice(0, max);
}

function mhVideoId(value) {
  const v = String(value || "").trim();
  if (!/^\d{1,10}$/.test(v)) throw new Error("视频标识无效");
  return v;
}

function mhDetailId(href) {
  const m = /\/mv\/detail\/(\d{1,10})(?:[?#\/]|$)/.exec(String(href || ""));
  return m ? m[1] : null;
}

function hasClass(node, cls) {
  const c = node && node.attrs && typeof node.attrs["class"] === "string" ? node.attrs["class"] : "";
  return c.split(/\s+/).indexOf(cls) !== -1;
}

// ---------- HTML 树遍历（host.parseHtml 返回 {tag, attrs, children, text}） ----------

function htmlTree(body) {
  const root = host.parseHtml(body);
  const pending = [root];
  while (pending.length > 0) {
    const node = pending.pop();
    for (const child of node.children || []) {
      child.parent = node;
      pending.push(child);
    }
  }
  return root;
}

function htmlNodes(root, match) {
  const found = [];
  const pending = [root];
  while (pending.length > 0) {
    const node = pending.pop();
    if (match(node)) found.push(node);
    const children = node.children || [];
    for (let i = children.length - 1; i >= 0; i--) pending.push(children[i]);
  }
  return found;
}

function firstDesc(root, match) {
  const list = htmlNodes(root, match);
  return list.length ? list[0] : null;
}

function isTextNode(node) {
  return node.tag === undefined && typeof node.text === "string";
}

function htmlAttr(node, name) {
  return node && node.attrs && typeof node.attrs[name] === "string" ? node.attrs[name] : "";
}

function htmlText(root) {
  const parts = [];
  for (const node of htmlNodes(root, isTextNode)) {
    if (node.parent && (node.parent.tag === "script" || node.parent.tag === "style")) continue;
    parts.push(node.text);
  }
  return parts.join(" ").split(/\s+/).filter((p) => p !== "").join(" ");
}

function closest(node, match) {
  let cur = node ? node.parent : null;
  while (cur) {
    if (match(cur)) return cur;
    cur = cur.parent;
  }
  return null;
}

// ---------- 请求 ----------

function fetchText(url, headers, timeoutMs) {
  const resp = host.fetch({
    method: "GET",
    url: url,
    headers: headers || { "User-Agent": UA, "Referer": ORIGIN + "/" },
    timeoutMs: timeoutMs || 15000,
  });
  if (resp.status === 429) throw new Error("源站请求过于频繁，请稍后重试");
  if (resp.status === 401 || resp.status === 403) throw new Error("源站拒绝访问，可能需要登录或网页验证");
  if (resp.status === 404) throw new Error("页面不存在：" + url);
  if (resp.status < 200 || resp.status >= 300) throw new Error("请求失败（HTTP " + resp.status + "）：" + url);
  const body = String(resp.body || "");
  if (/Just a moment|cf-challenge|Attention Required|请完成人机验证/.test(body)) {
    throw new Error("源站需要人机验证，请稍后重试");
  }
  return { body: body, url: resp.url || url };
}


/** 图床 .bnc 为 AES 密文，应用无法解密。
 *  多数资源同路径有明文图：优先 .jpg，没有则常见还有 .png / .webp / .jpeg。
 *  这里不能发 HTTP 探测，按扩展名回退列表交给 coverAddress 再试。 */
function normalizeCoverUrl(url) {
  if (!url) return "";
  url = String(url).trim();
  if (!url) return "";
  if (/\.bnc(\?|#|$)/i.test(url)) {
    // default preference: jpg (most common on this CDN)
    url = url.replace(/\.bnc(?=\?|#|$)/i, ".jpg");
  }
  return url;
}

/** 把封面 URL 转成若干明文候选（去重保序） */
function coverCandidates(url) {
  url = String(url || "").trim();
  if (!url) return [];
  const out = [];
  const push = (u) => { if (u && out.indexOf(u) === -1) out.push(u); };
  if (/\.bnc(\?|#|$)/i.test(url)) {
    push(url.replace(/\.bnc(?=\?|#|$)/i, ".jpg"));
    push(url.replace(/\.bnc(?=\?|#|$)/i, ".png"));
    push(url.replace(/\.bnc(?=\?|#|$)/i, ".webp"));
    push(url.replace(/\.bnc(?=\?|#|$)/i, ".jpeg"));
  } else if (/\.(jpg|jpeg|png|webp)(\?|#|$)/i.test(url)) {
    push(url);
    const base = url.replace(/\.(jpg|jpeg|png|webp)(?=\?|#|$)/i, "");
    push(base + ".jpg");
    push(base + ".png");
    push(base + ".webp");
    push(base + ".jpeg");
  } else {
    push(url);
  }
  return out;
}

function probeCoverUrl(url) {
  // HEAD/GET 探测候选，返回第一个像图片的地址
  const list = coverCandidates(url);
  for (let i = 0; i < list.length; i++) {
    const u = list[i];
    try {
      const res = host.fetch({
        method: "GET",
        url: u,
        headers: {
          "User-Agent": UA,
          "Referer": ORIGIN + "/",
          "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
        },
        timeoutMs: 8000,
        // some hosts support binary; even without, status/content-type helps
      });
      if (res.status >= 200 && res.status < 300) {
        const ct = String((res.headers && (res.headers["content-type"] || res.headers["Content-Type"])) || "");
        if (/image\//i.test(ct) || /\.(jpg|jpeg|png|webp)(\?|#|$)/i.test(u)) {
          // reject tiny HTML error bodies if body present
          const body = res.body;
          if (typeof body === "string" && body.length > 0 && /^\s*</.test(body)) continue;
          return u;
        }
      }
    } catch (e) { /* try next */ }
  }
  return list[0] || normalizeCoverUrl(url) || "";
}

function resolveMediaUrl(raw, base) {
  if (!raw || /[\r\n]/.test(raw)) return null;
  try {
    const url = host.resolveUrl(base, raw);
    const authority = /^https?:\/\/([^/?#]+)/i.exec(url);
    return authority && !/[@\s]/.test(authority[1]) ? url : null;
  } catch (e) {
    return null;
  }
}

function mhPage(path) {
  const res = fetchText(ORIGIN + path);
  return { root: htmlTree(res.body), url: res.url };
}

function formatDuration(seconds) {
  const s = Number(seconds);
  if (!isFinite(s) || s <= 0) return "";
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = Math.floor(s % 60);
  const mm = String(m).padStart(2, "0") + ":" + String(sec).padStart(2, "0");
  return h > 0 ? h + ":" + mm : mm;
}

// ---------- 详情页内嵌 JSON（const _detail_ = {...}） ----------

function extractDetailJson(scriptText) {
  const marker = "const _detail_ = ";
  const start = scriptText.indexOf(marker);
  if (start === -1) return null;
  let i = scriptText.indexOf("{", start + marker.length);
  if (i === -1) return null;
  let depth = 0;
  let inStr = false;
  let esc = false;
  for (let k = i; k < scriptText.length; k++) {
    const c = scriptText[k];
    if (inStr) {
      if (esc) esc = false;
      else if (c === "\\") esc = true;
      else if (c === '"') inStr = false;
    } else {
      if (c === '"') inStr = true;
      else if (c === "{") depth++;
      else if (c === "}") {
        depth--;
        if (depth === 0) {
          try { return JSON.parse(scriptText.slice(i, k + 1)); } catch (e) { return null; }
        }
      }
    }
  }
  return null;
}

function fetchDetailData(id) {
  const page = mhPage("/mv/detail/" + id);
  const scripts = htmlNodes(page.root, (n) => n.tag === "script");
  for (const s of scripts) {
    const parts = [];
    for (const t of htmlNodes(s, isTextNode)) parts.push(t.text);
    const text = parts.join("");
    if (text.indexOf("const _detail_") === -1) continue;
    const data = extractDetailJson(text);
    if (data && Number(data.id) === Number(id)) return { data: data, url: page.url };
  }
  throw new Error("详情结构已变化，未找到视频数据");
}

// ---------- 目录解析 ----------

function mhHasNextPage(page, pageNumber) {
  // 全部列表翻页是 /mv/all/page/N，分类列表翻页是 /mv/all/<code>/N，搜索是 /mv/search/<kw>/page/N
  const links = htmlNodes(page.root, (n) => n.tag === "a" && htmlAttr(n, "href") !== "");
  for (const a of links) {
    if (mhText(htmlText(a), 80) !== "下一页") continue;
    const href = htmlAttr(a, "href");
    if (href.endsWith("/page/" + (pageNumber + 1)) || href.endsWith("/" + (pageNumber + 1))) return true;
  }
  return false;
}

function mhCatalogCards(page, categoryName) {
  const items = [];
  const seen = {};
  const cards = htmlNodes(page.root, (n) => n.tag === "li" && hasClass(n, "jm-vcard"));
  for (const card of cards) {
    const a = firstDesc(card, (n) => n.tag === "a" && mhDetailId(htmlAttr(n, "href")));
    if (!a) continue;
    const id = mhDetailId(htmlAttr(a, "href"));
    if (!id || seen[id]) continue;
    const img = firstDesc(card, (n) => n.tag === "img");
    let title = "";
    if (img) title = mhText(htmlAttr(img, "alt"), 240);
    if (!title) {
      const h = firstDesc(card, (n) => n.tag === "h3");
      if (h) title = mhText(htmlText(h), 240);
    }
    if (!title) continue;
    seen[id] = true;
    const item = { id: host.dramaId(id), source: host.source, sourceId: id, title: title, name: title };
    if (categoryName) item.typeName = categoryName;
    if (img) {
      const poster = normalizeCoverUrl(resolveMediaUrl(htmlAttr(img, "data-src") || htmlAttr(img, "src"), page.url));
      if (poster && !/loading\.svg/i.test(poster)) item.cover = poster;
    }
    const dur = firstDesc(card, (n) => n.tag === "span" && hasClass(n, "jm-vcard__dur"));
    const tags = htmlNodes(card, (n) => n.tag === "span" && hasClass(n, "jm-tag"));
    const remark = dur ? mhText(htmlText(dur), 16) : "";
    const tagText = tags.map((t) => mhText(htmlText(t), 40)).filter((t) => t !== "").join(" · ");
    const desc = [remark, tagText].filter((t) => t !== "").join(" ｜ ");
    if (desc) { item.desc = desc; item.intro = desc; item.remark = remark || tagText; }
    items.push(item);
  }
  return items;
}

// ---------- 模块导出 ----------

function fetchCategories() {
  if (cachedCategories) return cachedCategories;
  try {
    const page = mhPage("/mv/all");
    const options = [];
    const seen = {};
    const links = htmlNodes(page.root, (n) => n.tag === "a" && /^\/mv\/all\/[a-z0-9]+$/.test(htmlAttr(n, "href")));
    for (const a of links) {
      const code = htmlAttr(a, "href").slice("/mv/all/".length);
      const text = mhText(htmlText(a), 80);
      if (code && text && !seen[code]) { seen[code] = true; options.push({ id: code, name: text }); }
    }
    if (options.length >= 2) { cachedCategories = options; return options; }
  } catch (e) { /* 掉到硬编码兜底 */ }
  cachedCategories = FALLBACK_CATEGORIES.slice();
  return cachedCategories;
}

function categories() {
  return fetchCategories();
}

function validCategory(category) {
  if (category === "" || category === null || category === undefined) return true;
  try {
    const list = fetchCategories();
    for (let i = 0; i < list.length; i++) {
      if (list[i].id === String(category)) return true;
    }
    return false;
  } catch (e) {
    return true;
  }
}

function categoryNameOf(code) {
  if (!code) return "";
  const list = fetchCategories();
  for (let i = 0; i < list.length; i++) {
    if (list[i].id === String(code)) return list[i].name;
  }
  return "";
}

function catalogPage(page, category) {
  const cat = category ? String(category) : "";
  if (cat && !/^[a-z0-9]{2,12}$/.test(cat)) throw new Error("分类无效");
  if (cat && !validCategory(cat)) throw new Error("没有这个分类");
  let path = "/mv/all";
  if (cat) path += "/" + cat;
  // 全部列表翻页是 /mv/all/page/N，分类列表翻页是 /mv/all/<code>/N
  if (page > 1) path += cat ? "/" + page : "/page/" + page;
  const pg = mhPage(path);
  const items = mhCatalogCards(pg, categoryNameOf(cat));
  if (!items.length) {
    const wall = firstDesc(pg.root, (n) => hasClass(n, "jm-vl-wall") || hasClass(n, "jm-grid--video"));
    if (!wall) throw new Error("目录结构已变化，未找到视频列表");
  }
  return { items: items, hasMore: mhHasNextPage(pg, page) };
}

function search(page, query) {
  const q = String(query || "").trim();
  if (!q) return { items: [], hasMore: false };
  if (q.length > 200) throw new Error("搜索词过长");
  let path = "/mv/search/" + encodeURIComponent(q);
  if (page > 1) path += "/page/" + page;
  const pg = mhPage(path);
  const items = [];
  const seen = {};
  const rows = htmlNodes(pg.root, (n) => n.tag === "a" && hasClass(n, "jm-rrow") && htmlAttr(n, "data-type") === "video");
  for (const row of rows) {
    const id = mhDetailId(htmlAttr(row, "href"));
    if (!id || seen[id]) continue;
    const img = firstDesc(row, (n) => n.tag === "img");
    let title = "";
    const titleEl = firstDesc(row, (n) => hasClass(n, "jm-rrow__title"));
    if (titleEl) title = mhText(htmlText(titleEl), 240);
    if (!title && img) title = mhText(htmlAttr(img, "alt"), 240);
    if (!title) continue;
    seen[id] = true;
    const item = { id: host.dramaId(id), source: host.source, sourceId: id, title: title, name: title };
    const catEl = firstDesc(row, (n) => hasClass(n, "jm-rrow__c"));
    if (catEl) item.typeName = mhText(htmlText(catEl), 80);
    if (img) {
      const poster = normalizeCoverUrl(resolveMediaUrl(htmlAttr(img, "data-src") || htmlAttr(img, "src"), pg.url));
      if (poster && !/loading\.svg/i.test(poster)) item.cover = poster;
    }
    const timeEl = firstDesc(row, (n) => hasClass(n, "jm-rrow__time"));
    if (timeEl) {
      const t = mhText(htmlText(timeEl), 80);
      if (t) { item.desc = t; item.intro = t; }
    }
    items.push(item);
  }
  if (!items.length) {
    const list = firstDesc(pg.root, (n) => hasClass(n, "jm-rlist--search"));
    if (!list) throw new Error("搜索结构已变化，未找到搜索结果");
  }
  return { items: items, hasMore: mhHasNextPage(pg, page) };
}

function detail(sourceId) {
  const id = mhVideoId(sourceId);
  const got = fetchDetailData(id);
  const d = got.data;
  const title = mhText(d.title, 240);
  if (!title) throw new Error("详情结构已变化，未找到标题");
  const cover = probeCoverUrl(resolveMediaUrl(d.cover, got.url) || "");
  const durText = formatDuration(d.duration);
  const descParts = [];
  if (d.category_Str) descParts.push(mhText(d.category_Str, 80));
  if (durText) descParts.push("时长 " + durText);
  if (d.view_num) descParts.push("观看 " + mhText(d.view_num, 40));
  if (d.created_at_str) descParts.push(mhText(d.created_at_str, 40));
  const desc = descParts.join(" · ");
  const drama = {
    id: host.dramaId(id),
    source: host.source,
    sourceId: id,
    title: title,
    name: title,
    desc: desc,
    intro: desc,
    cover: cover || "",
  };
  if (d.category_Str) drama.typeName = mhText(d.category_Str, 80);
  const chapters = [{
    id: host.chapterId(id, "play"),
    source: host.source,
    title: "正片",
    videoUrl: ORIGIN + "/mv/detail/" + id,
    currentEpisode: 1,
    pageUrl: ORIGIN + "/mv/detail/" + id,
    referer: ORIGIN + "/",
  }];
  return { drama: drama, chapters: chapters };
}

function resolveMedia(task) {
  const chapter = (task && task.chapter) || {};
  let id = "";
  const cid = String(chapter.id || "");
  if (cid.indexOf("mh18:") === 0) {
    const rest = cid.slice(5);
    const c = rest.indexOf(":");
    id = c > 0 ? rest.slice(0, c) : rest;
  }
  if (!id) id = mhDetailId(chapter.videoUrl || chapter.pageUrl || "");
  if (!id) throw new Error("选集信息缺失，请重新打开详情");
  id = mhVideoId(id);
  // 每次播放都刷新详情页，取带时效 token 的新播放地址
  const got = fetchDetailData(id);
  const d = got.data;
  if (!d.view_url) {
    if (Number(d.coin) > 0) throw new Error("该视频需要金币或会员，请在源站查看");
    throw new Error("未找到播放地址，可能需要登录或视频已下架");
  }
  const url = resolveMediaUrl(d.view_url, got.url);
  if (!url) throw new Error("播放地址无效");
  return host.finishMedia({
    url: url,
    credentials: { userAgent: UA },
    referer: got.url,
    variants: [],
  });
}

function recommendations(genre, cursor, seen) {
  const pg = mhPage("/mv/all");
  const items = mhCatalogCards(pg, "");
  return { items: items, cursor: null, hasMore: false };
}

function validRecommendation(genre, cursor) {
  // 本模块的推荐不区分 genre，任何 genre 都有效
  return null;
}


function coverAddress(drama, sourceId) {
  let raw = (drama && (drama.cover || drama.coverUrl)) || "";
  // drama.cover may already be .jpg-normalized; recover .bnc stem if needed
  if (raw) {
    const hit = probeCoverUrl(raw);
    if (hit) return hit;
  }
  // detail fallback
  try {
    const id = String(sourceId || (drama && drama.sourceId) || "").replace(/\D/g, "");
    if (!id) return normalizeCoverUrl(raw) || "";
    const got = fetchText(ORIGIN + "/mv/detail/" + id);
    const root = htmlTree(got.body);
    // prefer embedded json cover
    const scripts = htmlNodes(root, (n) => n.tag === "script");
    for (let i = 0; i < scripts.length; i++) {
      const t = htmlText(scripts[i]) || (scripts[i].text || "");
      // reuse extract if available via page text
    }
    const m = /"cover"\s*:\s*"([^"]+)"/.exec(got.body);
    if (m) {
      const abs = resolveMediaUrl(m[1].replace(/\\u002F/g, "/"), got.url) || m[1];
      const hit = probeCoverUrl(abs);
      if (hit) return hit;
    }
  } catch (e) {}
  return normalizeCoverUrl(raw) || "";
}

module.exports = {
  coverAddress: coverAddress,
  categories,
  validCategory,
  catalogPage,
  search,
  detail,
  resolveMedia,
  validRecommendation,
  recommendations,
};
