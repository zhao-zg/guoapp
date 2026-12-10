const siteBaseUrl = "https://missav.ws";
const siteCandidates = [
  "https://missav.ws",
  "https://missav.ai",
  "https://missav.live",
  "https://missav.fans",
  "https://missav.media",
];
const userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/139.0.0.0 Safari/537.36";
const channel = "MissAV";

const slugPattern = /^[a-z0-9][a-z0-9._-]{0,127}$/;
const pagePattern = /[?&]page=([0-9]{1,7})/;
const mediaPattern = /https?:\/\/[^\s"'<>\\]+\.m3u8[^\s"'<>\\]*/g;
const packedPattern = /eval\(function\(p,a,c,k,e,d\)\{.*?\}\('((?:[^'\\]|\\.)*)',([0-9]+),([0-9]+),'((?:[^'\\]|\\.)*)'\.split\('\|'\)/gs;
const languageSegments = ["cn", "en", "ja", "ko", "ms", "th", "tw"];
const reservedSlugs = [
  "new", "release", "genres", "actresses", "makers", "search", "vip", "site", "playlists",
  "saved", "login", "logout", "register", "today-hot", "weekly-hot", "monthly-hot",
  "chinese-subtitle", "english-subtitle", "uncensored-leak", "vr", "articles", "about",
  "terms", "privacy", "dmca", "contact", "random", "ranking", "rankings", "actresses-ranking",
];

function truncate(text, limit) {
  const trimmed = text.trim();
  const characters = Array.from(trimmed);
  return characters.length <= limit ? trimmed : characters.slice(0, limit).join("") + "...";
}

function firstNonEmpty(...values) {
  for (const value of values) {
    if (typeof value === "string" && value.trim() !== "") {
      return value.trim();
    }
  }
  return "";
}

function pad2(value) {
  return value < 10 ? "0" + value : String(value);
}

function normalizeDate(text) {
  const matches = String(text).trim().match(/\d{4}-\d{1,2}-\d{1,2}/g) || [];
  for (const match of matches) {
    const [year, month, day] = match.split("-").map((part) => parseInt(part, 10));
    if (year >= 2000 && year <= 2100 && month >= 1 && month <= 12 && day >= 1 && day <= 31) {
      return year + "-" + pad2(month) + "-" + pad2(day);
    }
  }
  return "";
}

function validDate(date) {
  const [year, month, day] = date.split("-").map((part) => parseInt(part, 10));
  const parsed = new Date(Date.UTC(year, month - 1, day));
  return parsed.getUTCFullYear() === year && parsed.getUTCMonth() === month - 1 && parsed.getUTCDate() === day;
}

function releaseDate(value) {
  value = String(value || "").trim();
  if (/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/i.test(value)) {
    const stamp = Date.parse(value.replace(/(\.\d{3})\d+/, "$1"));
    if (!isNaN(stamp)) {
      const date = new Date(stamp + 8 * 3600 * 1000);
      value = date.getUTCFullYear() + "-" + pad2(date.getUTCMonth() + 1) + "-" + pad2(date.getUTCDate());
    }
  }
  const date = normalizeDate(value);
  return date !== "" && validDate(date) ? date : "";
}

function parseAddress(raw) {
  try {
    return host.parseUrl(raw);
  } catch (error) {
    return null;
  }
}

function htmlUnescape(text) {
  const named = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: "\u00a0" };
  return text.replace(/&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, (entity, body) => {
    if (body[0] === "#") {
      const code = body[1] === "x" || body[1] === "X" ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10);
      return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : entity;
    }
    return Object.prototype.hasOwnProperty.call(named, body) ? named[body] : entity;
  });
}

function resolveUrl(base, ref) {
  ref = htmlUnescape(String(ref || "")).trim();
  if (ref === "") {
    return "";
  }
  ref = ref.replace(/\\\//g, "/");
  if (ref.startsWith("//")) {
    return "https:" + ref;
  }
  const parsed = parseAddress(ref);
  if (!parsed) {
    return ref;
  }
  let resolved = parsed.href;
  if (parsed.scheme === "") {
    try {
      resolved = host.resolveUrl(base, ref);
    } catch (error) {
      return ref;
    }
  }
  return resolved.replace(/^http:/, "https:");
}

function pathEscape(text) {
  const kept = { "%24": "$", "%26": "&", "%2B": "+", "%2C": ",", "%3A": ":", "%3B": ";", "%3D": "=", "%40": "@" };
  return encodeURIComponent(text)
    .replace(/[!'()*]/g, (character) => "%" + character.charCodeAt(0).toString(16).toUpperCase())
    .replace(/%(?:24|26|2B|2C|3A|3B|3D|40)/g, (escaped) => kept[escaped]);
}

function decodeText(text) {
  try {
    return decodeURIComponent(text);
  } catch (error) {
    return text;
  }
}

function htmlTree(body) {
  if (body.length > 4 << 20) {
    throw new Error("站源页面过大");
  }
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
  if (!root) {
    return found;
  }
  const pending = [root];
  while (pending.length > 0) {
    const node = pending.pop();
    if (match(node)) {
      found.push(node);
    }
    const children = node.children || [];
    for (let index = children.length - 1; index >= 0; index--) {
      pending.push(children[index]);
    }
  }
  return found;
}

function htmlAttr(node, name) {
  return node && node.attrs && typeof node.attrs[name] === "string" ? node.attrs[name] : "";
}

function htmlClass(node, name) {
  return htmlAttr(node, "class").split(/\s+/).includes(name);
}

function htmlFirstClass(root, name) {
  return htmlNodes(root, (node) => htmlClass(node, name))[0] || null;
}

function htmlText(root) {
  const parts = [];
  for (const node of htmlNodes(root, (node) => node.tag === undefined && typeof node.text === "string")) {
    if (node.parent && (node.parent.tag === "script" || node.parent.tag === "style")) {
      continue;
    }
    parts.push(node.text);
  }
  return parts.join(" ").split(/\s+/).filter((part) => part !== "").join(" ");
}

function tagged(...names) {
  return (node) => names.includes(node.tag);
}

function validCategory(category) {
  if (category === "") {
    return true;
  }
  return category.length <= 96 && !/[/\\?#\x00\r\n]/.test(category);
}

function coverAddress(raw, base, preferThumb) {
  raw = String(raw || "").trim();
  if (raw === "" || raw.startsWith("data:")) {
    return "";
  }
  const parsed = parseAddress(resolveUrl(base || siteBaseUrl + "/", raw));
  if (!parsed || (parsed.scheme !== "https" && parsed.scheme !== "http") || parsed.hostname === "" || parsed.userInfo) {
    return "";
  }
  let href = parsed.href;
  // 列表页优先用缩略图，加快封面加载
  if (preferThumb) {
    href = href.replace(/\/cover-n(\.\w+)(?:\?.*)?$/i, "/cover-t$1");
    href = href.replace(/\/cover(\.\w+)(?:\?.*)?$/i, "/cover-t$1");
  }
  return href;
}

function contentSegments(href) {
  const parsed = parseAddress(String(href || "").trim());
  if (!parsed) {
    return [];
  }
  const segments = String(parsed.path || "").split("/").filter((segment) => segment !== "");
  if (segments.length > 0 && /^dm[0-9]+$/.test(segments[0])) {
    segments.shift();
  }
  if (segments.length > 0 && languageSegments.includes(segments[0].toLowerCase())) {
    segments.shift();
  }
  return segments;
}

function cardSlug(href) {
  const segments = contentSegments(href);
  if (segments.length !== 1) {
    return "";
  }
  const slug = segments[0].trim();
  if (!slugPattern.test(slug) || reservedSlugs.includes(slug.toLowerCase())) {
    return "";
  }
  return slug;
}

function genreSlug(href) {
  const segments = contentSegments(href);
  if (segments.length !== 2 || segments[0].toLowerCase() !== "genres") {
    return "";
  }
  return decodeText(segments[1]).trim();
}

function metadataOf(document) {
  const metadata = {};
  for (const node of htmlNodes(document, tagged("meta"))) {
    const key = firstNonEmpty(htmlAttr(node, "property"), htmlAttr(node, "name"));
    const value = htmlAttr(node, "content").trim();
    if (key !== "" && value !== "" && !metadata[key]) {
      metadata[key] = value;
    }
  }
  return metadata;
}

function heading(document) {
  for (const node of htmlNodes(document, tagged("h1"))) {
    const text = htmlText(node);
    if (text !== "") {
      return text;
    }
  }
  return "";
}

function poster(document) {
  for (const node of htmlNodes(document, tagged("video"))) {
    const value = htmlAttr(node, "data-poster");
    if (value !== "") {
      return value;
    }
  }
  return "";
}

function cardImage(card) {
  let fallback = null;
  for (const image of htmlNodes(card, tagged("img"))) {
    const source = htmlAttr(image, "data-src");
    if (source !== "" && !source.startsWith("data:")) {
      return image;
    }
    if (fallback === null) {
      const plain = htmlAttr(image, "src");
      if (plain !== "" && !plain.startsWith("data:")) {
        fallback = image;
      }
    }
  }
  return fallback;
}

function parseCards(document, base) {
  const cards = htmlNodes(document, (node) => node.tag === "div" && htmlClass(node, "thumbnail") && htmlClass(node, "group"));
  const items = [];
  const seen = new Set();
  for (const card of cards) {
    if (items.length >= 80) {
      break;
    }
    let slug = "";
    for (const anchor of htmlNodes(card, tagged("a"))) {
      slug = cardSlug(htmlAttr(anchor, "href"));
      if (slug !== "") {
        break;
      }
    }
    if (slug === "" || seen.has(slug)) {
      continue;
    }
    const image = cardImage(card);
    let title = htmlText(htmlFirstClass(card, "my-2"));
    if (title === "" && image !== null) {
      title = htmlAttr(image, "alt").trim();
    }
    if (title === "") {
      title = slug.toUpperCase();
    }
    if (image === null && title === slug.toUpperCase()) {
      continue;
    }
    const cover = image === null ? "" : coverAddress(firstNonEmpty(htmlAttr(image, "data-src"), htmlAttr(image, "src")), base, true);
    const badge = htmlNodes(card, (node) => node.tag === "span" && htmlClass(node, "absolute") && (htmlClass(node, "bottom-1") || htmlClass(node, "left-1")))[0];
    seen.add(slug);
    items.push({
      id: host.dramaId(slug),
      source: host.source,
      sourceId: slug,
      title: truncate(title, 512),
      name: truncate(title, 512),
      cover,
      coverUrl: cover,
      channelName: channel,
      categoryName: "视频",
      remark: truncate(badge ? htmlText(badge) : "", 32),
    });
  }
  return items;
}

function hasMorePages(document, page) {
  let maxPage = 0;
  for (const anchor of htmlNodes(document, tagged("a"))) {
    const match = htmlAttr(anchor, "href").match(pagePattern);
    if (match) {
      maxPage = Math.max(maxPage, parseInt(match[1], 10));
    }
    if (htmlAttr(anchor, "rel") === "next") {
      return true;
    }
  }
  return maxPage > page;
}

function tagsOf(document) {
  const tags = [];
  for (const anchor of htmlNodes(document, tagged("a"))) {
    if (genreSlug(htmlAttr(anchor, "href")) === "") {
      continue;
    }
    const text = htmlText(anchor);
    if (text === "" || tags.includes(text) || Array.from(text).length > 48) {
      continue;
    }
    tags.push(text);
    if (tags.length >= 16) {
      break;
    }
  }
  return tags;
}

function digit(value) {
  if (value > 35) {
    return String.fromCharCode(value + 29);
  }
  if (value < 10) {
    return String.fromCharCode(48 + value);
  }
  return String.fromCharCode(97 + value - 10);
}

function symbol(index, radix) {
  return index < radix ? digit(index) : symbol(Math.floor(index / radix), radix) + digit(index % radix);
}

function unpack(match) {
  const radix = parseInt(match[2], 10);
  const count = parseInt(match[3], 10);
  if (!(radix >= 2 && radix <= 64) || !(count >= 1 && count <= 2048)) {
    return "";
  }
  let payload = match[1].replace(/\\'/g, "'").replace(/\\\\/g, "\\");
  const words = match[4].split("|");
  for (let index = count - 1; index >= 0; index--) {
    if (index >= words.length || words[index] === "") {
      continue;
    }
    const pattern = new RegExp("\\b" + symbol(index, radix) + "\\b", "g");
    payload = payload.replace(pattern, () => words[index]);
  }
  return payload;
}

function cleanMediaUrl(raw) {
  let address = String(raw || "").replace(/\\\//g, "/");
  // 去掉源码换行/空白导致的 UUID 断字（如 8881- ba20...）
  address = address.replace(/\s+/g, "").trim();
  if (address === "" || address.indexOf(".m3u8") < 0) {
    return "";
  }
  const m3u8At = address.toLowerCase().indexOf(".m3u8");
  if (m3u8At >= 0) {
    address = address.slice(0, m3u8At + 5);
  }
  if (!/^https?:\/\//i.test(address)) {
    return "";
  }
  return address;
}

function mediaScore(address) {
  let score = 0;
  if (/surrit\.com|mrstcdn\.store|fourhoi\.com/i.test(address)) {
    score += 100000;
  }
  // 主播放列表优先，避免直接打固定清晰度分片失败
  if (/\/playlist\.m3u8(?:[?#]|$)/i.test(address)) {
    score += 50000;
  }
  const quality = address.match(/\/(\d{3,4})p\//);
  if (quality) {
    const q = parseInt(quality[1], 10);
    // 720/1080 优先，过高过低降权
    score += (q >= 720 && q <= 1080) ? q : Math.floor(q / 2);
  }
  return score;
}

function expandMediaMirrors(address) {
  const cleaned = cleanMediaUrl(address);
  if (cleaned === "") {
    return [];
  }
  const mirrors = [cleaned];
  const uuidMatch = cleaned.match(/([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})/i);
  if (uuidMatch) {
    const id = uuidMatch[1].toLowerCase();
    const hosts = [
      "https://surrit.com/",
      "https://c-surrit.mrstcdn.store/",
      "https://d-surrit.mrstcdn.store/",
      "https://surrit.mrstcdn.store/",
    ];
    for (const hostPrefix of hosts) {
      mirrors.push(hostPrefix + id + "/playlist.m3u8");
      mirrors.push(hostPrefix + id + "/720p/video.m3u8");
      mirrors.push(hostPrefix + id + "/480p/video.m3u8");
    }
  }
  if (/surrit\.com/i.test(cleaned)) {
    mirrors.push(cleaned.replace(/https?:\/\/[^/]*surrit\.com/i, "https://c-surrit.mrstcdn.store"));
    mirrors.push(cleaned.replace(/https?:\/\/[^/]*surrit\.com/i, "https://d-surrit.mrstcdn.store"));
  }
  if (/mrstcdn\.store/i.test(cleaned)) {
    mirrors.push(cleaned.replace(/https?:\/\/[^/]*mrstcdn\.store/i, "https://surrit.com"));
  }
  const unique = [];
  for (const item of mirrors) {
    const url = cleanMediaUrl(item);
    if (url !== "" && unique.indexOf(url) < 0) {
      unique.push(url);
    }
  }
  return unique.sort((left, right) => mediaScore(right) - mediaScore(left));
}

function mediaCandidates(body) {
  body = String(body || "");
  const found = [];
  const add = (raw) => {
    const address = cleanMediaUrl(raw);
    if (address !== "" && found.indexOf(address) < 0) {
      found.push(address);
    }
  };
  for (const address of body.match(mediaPattern) || []) {
    add(address);
  }
  for (const match of body.matchAll(packedPattern)) {
    for (const address of unpack(match).match(mediaPattern) || []) {
      add(address);
    }
  }
  if (found.length === 0) {
    const loose = body.replace(/\s+/g, "").match(/(?:surrit\.com|mrstcdn\.store)\/?([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})/i);
    if (loose) {
      add("https://surrit.com/" + loose[1] + "/playlist.m3u8");
    }
  }
  const expanded = [];
  for (const address of found) {
    for (const mirror of expandMediaMirrors(address)) {
      if (expanded.indexOf(mirror) < 0) {
        expanded.push(mirror);
      }
    }
  }
  return expanded.sort((left, right) => mediaScore(right) - mediaScore(left));
}

function rememberSite(base) {
  try {
    if (host.loadState("site") !== base) {
      host.saveState("site", base);
    }
  } catch (error) {
  }
}

function siteBases() {
  let remembered = "";
  try {
    remembered = String(host.loadState("site") || "").trim();
  } catch (error) {
    remembered = "";
  }
  const bases = [];
  if (siteCandidates.includes(remembered)) {
    bases.push(remembered);
  }
  for (const base of siteCandidates) {
    if (!bases.includes(base)) {
      bases.push(base);
    }
  }
  return bases;
}

function challengePage(body) {
  const head = String(body || "").slice(0, 4096).toLowerCase();
  return head.includes("just a moment") || head.includes("cf-chl") || head.includes("challenge-platform") ||
    head.includes("attention required") || head.includes("请稍候") || head.includes("檢查您的瀏覽器");
}

function fetchPage(paths, accept) {
  const bases = siteBases();
  let lastError = null;
  // 记住域名后最多再试 2 个备用站，避免每次全量遍历
  const maxBases = bases.length > 0 && siteCandidates.includes(bases[0]) ? Math.min(bases.length, 3) : bases.length;
  for (let bi = 0; bi < maxBases; bi++) {
    const base = bases[bi];
    for (const path of paths) {
      let response;
      try {
        response = host.fetchText({ url: base + path, referer: base + "/", userAgent });
      } catch (error) {
        lastError = error;
        const status = Number(error && error.status) || 0;
        if (status >= 400 && status < 500 && status !== 429) {
          continue;
        }
        break;
      }
      const body = String((response && response.body) || "");
      if (body.trim() === "" || challengePage(body) || (accept && !accept(body))) {
        lastError = new Error("MissAV 页面内容异常，请稍后重试或更换网络");
        continue;
      }
      rememberSite(base);
      return { base, url: base + path, path, body };
    }
  }
  throw lastError || new Error("MissAV 无法连接");
}

const specialCategories = {
  "chinese-subtitle": {
    name: "中文字幕",
    paths: (suffix) => [
      "/cn/chinese-subtitle" + suffix,
      "/dm278/cn/chinese-subtitle" + suffix,
      "/chinese-subtitle" + suffix,
    ],
  },
  "english-subtitle": {
    name: "英文字幕",
    paths: (suffix) => [
      "/en/english-subtitle" + suffix,
      "/dm24/en/english-subtitle" + suffix,
      "/english-subtitle" + suffix,
    ],
  },
  "uncensored-leak": {
    name: "无码流出",
    paths: (suffix) => [
      "/uncensored-leak" + suffix,
      "/cn/uncensored-leak" + suffix,
      "/dm817/uncensored-leak" + suffix,
    ],
  },
  "today-hot": {
    name: "今日热门",
    paths: (suffix) => [
      "/cn/today-hot" + suffix,
      "/dm301/cn/today-hot" + suffix,
      "/today-hot" + suffix,
    ],
  },
  "weekly-hot": {
    name: "本周热门",
    paths: (suffix) => [
      "/cn/weekly-hot" + suffix,
      "/dm302/cn/weekly-hot" + suffix,
      "/weekly-hot" + suffix,
    ],
  },
  "monthly-hot": {
    name: "本月热门",
    paths: (suffix) => [
      "/cn/monthly-hot" + suffix,
      "/dm303/cn/monthly-hot" + suffix,
      "/monthly-hot" + suffix,
    ],
  },
  "vr": {
    name: "VR",
    paths: (suffix) => [
      "/cn/genres/vr" + suffix,
      "/cn/vr" + suffix,
      "/genres/vr" + suffix,
    ],
  },
};

function loadJsonState(key) {
  try {
    const raw = host.loadState(key);
    if (!raw) {
      return null;
    }
    return JSON.parse(String(raw));
  } catch (error) {
    return null;
  }
}

function saveJsonState(key, value) {
  try {
    host.saveState(key, JSON.stringify(value));
  } catch (error) {
  }
}

function prioritizePaths(category, paths) {
  const remembered = loadJsonState("path:" + category);
  if (!remembered || !remembered.path) {
    return paths;
  }
  const hit = paths.filter((path) => path === remembered.path || path.startsWith(remembered.path.split("?")[0]));
  if (hit.length === 0) {
    // 记住的是不带 query 的路径前缀
    const prefix = String(remembered.path || "").split("?")[0];
    const rebuilt = paths.slice();
    for (let i = 0; i < rebuilt.length; i++) {
      if (rebuilt[i].split("?")[0] === prefix) {
        const [preferred] = rebuilt.splice(i, 1);
        rebuilt.unshift(preferred);
        return rebuilt;
      }
    }
    return paths;
  }
  return hit.concat(paths.filter((path) => path !== hit[0]));
}

function fetchCatalogPage(page, category, query) {
  if (page < 1 || page > 1000000 || query.length > 256 || !validCategory(category)) {
    throw new Error("MissAV 目录查询参数无效");
  }
  const suffix = "?page=" + page;
  let paths;
  if (query !== "") {
    const escaped = pathEscape(query);
    paths = ["/cn/search/" + escaped + suffix, "/search/" + escaped + suffix];
  } else if (category !== "" && Object.prototype.hasOwnProperty.call(specialCategories, category)) {
    paths = prioritizePaths(category, specialCategories[category].paths(suffix));
  } else if (category !== "") {
    const escaped = pathEscape(category);
    paths = prioritizePaths("genre:" + category, ["/cn/genres/" + escaped + suffix, "/genres/" + escaped + suffix]);
  } else {
    paths = prioritizePaths("new", ["/cn/new" + suffix, "/new" + suffix, "/" + suffix]);
  }
  let lastError = null;
  let emptyPage = false;
  const acceptCatalog = (body) => {
    if (body.includes("thumbnail")) {
      return true;
    }
    if (body.includes("未有记录") || body.includes("未有記錄") || body.includes("No results") || body.includes("找不到页面") || body.includes("page=")) {
      return true;
    }
    return false;
  };
  for (const path of paths) {
    let pageResult;
    try {
      pageResult = fetchPage([path], acceptCatalog);
    } catch (error) {
      lastError = error;
      continue;
    }
    const document = htmlTree(pageResult.body);
    const items = parseCards(document, pageResult.base);
    if (items.length > 0) {
      const key = Object.prototype.hasOwnProperty.call(specialCategories, category)
        ? category
        : (category !== "" ? "genre:" + category : "new");
      saveJsonState("path:" + key, { path: String(pageResult.path || path).split("?")[0], ts: Date.now() });
      return { items, hasMore: hasMorePages(document, page) };
    }
    emptyPage = true;
  }
  if (emptyPage) {
    if (page === 1 && query === "" && category === "") {
      throw new Error("MissAV 未返回应有的目录页，请重试");
    }
    return { items: [], hasMore: false };
  }
  throw lastError || new Error("MissAV 无法连接");
}

module.exports = {
  validCategory,

  categories() {
    const fixed = [
      { id: "chinese-subtitle", name: "中文字幕" },
      { id: "english-subtitle", name: "英文字幕" },
      { id: "uncensored-leak", name: "无码流出" },
      { id: "today-hot", name: "今日热门" },
      { id: "weekly-hot", name: "本周热门" },
      { id: "monthly-hot", name: "本月热门" },
      { id: "vr", name: "VR" },
    ];
    const cached = loadJsonState("categories");
    if (cached && Array.isArray(cached.items) && cached.ts && (Date.now() - cached.ts) < 15 * 60 * 1000) {
      return cached.items;
    }
    const pageResult = fetchPage(["/cn/genres", "/genres"], (body) => body.includes("genres") || body.includes("thumbnail"));
    const document = htmlTree(pageResult.body);
    const order = [];
    const names = {};
    for (const anchor of htmlNodes(document, tagged("a"))) {
      const slug = genreSlug(htmlAttr(anchor, "href"));
      if (slug === "" || !validCategory(slug)) {
        continue;
      }
      if (Object.prototype.hasOwnProperty.call(specialCategories, slug)) {
        continue;
      }
      const name = htmlText(anchor);
      if (name === "") {
        continue;
      }
      if (!Object.prototype.hasOwnProperty.call(names, slug)) {
        names[slug] = name;
        order.push(slug);
      } else if (Array.from(name).length < Array.from(names[slug]).length) {
        names[slug] = name;
      }
    }
    const dynamic = order.slice(0, 120).map((slug) => ({ id: slug, name: truncate(names[slug], 48) }));
    const items = fixed.concat(dynamic);
    saveJsonState("categories", { ts: Date.now(), items });
    return items;
  },

  catalogPage(page, category) {
    return fetchCatalogPage(page, category, "");
  },

  search(page, query) {
    query = query.trim();
    if (query === "" || query.length > 256) {
      throw new Error("MissAV 搜索关键词无效");
    }
    return fetchCatalogPage(page, "", query);
  },

  detail(sourceId) {
    if (!slugPattern.test(sourceId)) {
      throw new Error("MissAV 视频 ID 无效");
    }
    const pageResult = fetchPage(["/cn/" + sourceId, "/" + sourceId], (body) => body.includes("og:title") || body.includes("og:image"));
    const document = htmlTree(pageResult.body);
    const metadata = metadataOf(document);
    const title = firstNonEmpty(heading(document), metadata["og:title"], metadata["twitter:title"]);
    if (title === "") {
      throw new Error("MissAV 详情缺少视频标题");
    }
    const description = firstNonEmpty(metadata["og:description"], metadata["description"]);
    const cover = coverAddress(firstNonEmpty(metadata["og:image"], metadata["twitter:image"], poster(document)), pageResult.base);
    const drama = {
      id: host.dramaId(sourceId),
      source: host.source,
      sourceId,
      title: truncate(title, 512),
      name: truncate(title, 512),
      desc: truncate(description, 12000),
      intro: truncate(description, 12000),
      cover,
      coverUrl: cover,
      channelName: channel,
      categoryName: "视频",
      onlineDate: releaseDate(metadata["og:video:release_date"]),
      tags: tagsOf(document),
      totalEpisode: 1,
      episodeCount: 1,
    };
    const chapter = {
      id: host.chapterId(sourceId, sourceId),
      source: host.source,
      title: "正片",
      currentEpisode: 1,
      videoUrl: "missav-play://" + sourceId,
      pageUrl: pageResult.url,
      referer: pageResult.url,
    };
    return { drama, chapters: [chapter] };
  },

  resolveMedia(task) {
    const dramaPrefix = host.source + ":";
    const sourceId = String(task.dramaId || "").startsWith(dramaPrefix) ? task.dramaId.slice(dramaPrefix.length).trim() : "";
    if (!slugPattern.test(sourceId) || !String((task.chapter && task.chapter.id) || "").startsWith(host.chapterId(sourceId, ""))) {
      throw new Error("MissAV 播放分集信息无效，请刷新详情");
    }
    const pageResult = fetchPage(
      ["/cn/" + sourceId, "/" + sourceId, "/en/" + sourceId],
      (body) => body.includes("surrit") || body.includes("mrstcdn") || body.includes(".m3u8")
    );
    const candidates = mediaCandidates(pageResult.body);
    if (candidates.length === 0) {
      throw new Error("MissAV 页面里未解析到播放地址");
    }
    let lastError = null;
    const maxTry = Math.min(candidates.length, 8);
    for (let i = 0; i < maxTry; i++) {
      const address = candidates[i];
      try {
        return host.prepareWebMedia({
          url: address,
          referer: pageResult.url,
          headers: {
            "User-Agent": userAgent,
            "Referer": pageResult.url,
            "Origin": pageResult.base,
            "Accept": "*/*",
          },
        }, channel);
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError || new Error("MissAV 播放地址不可用，请重试或切换网络");
  },
};
