const siteBaseUrl = "https://www.huaduys.vip";
const siteMirrorUrl = "https://huaduys.vip";
const userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) " +
  "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/139.0.0.0 Safari/537.36";
const channel = "花都影视";

const showCategories = [
  { slug: "zhongziwuma", name: "中字无码" },
  { slug: "zhongziyouma", name: "中字有码" },
  { slug: "bubingwuma", name: "步兵无码" },
  { slug: "qibingyouma", name: "骑兵有码" },
  { slug: "guochanchuanmei", name: "国产传媒" },
  { slug: "guochanjingpin", name: "国产精品" },
  { slug: "tangxinVlog", name: "糖心Vlog" },
  { slug: "zhongzilifan", name: "中字里番" },
  { slug: "3Ddongman", name: "3D动漫" },
  { slug: "AIduanju", name: "AI短剧" },
  { slug: "oumeizhongzi", name: "欧美中字" },
];
const typeCategories = [
  { slug: "zhongwenzimu", name: "中文字幕" },
  { slug: "wuzimu", name: "无字幕" },
  { slug: "guochan", name: "国产" },
  { slug: "dongman", name: "动漫" },
  { slug: "oumei", name: "欧美" },
];
const allCategories = [{ id: "home:hot", name: "今日热播" }];
for (const entry of showCategories) {
  allCategories.push({ id: "show:" + entry.slug, name: entry.name });
}
for (const entry of typeCategories) {
  allCategories.push({ id: "type:" + entry.slug, name: entry.name });
}

const detailPattern = /\/voddetail(\d+)\.html/;
const playPattern = /\/vodplay\/(\d+)-(\d+)-(\d+)\.html/;
const mediaPattern = /https?:\/\/[^\s"'<>\\]+\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?/g;

function truncate(text, limit) {
  const trimmed = String(text || "").trim();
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

function htmlUnescape(text) {
  const named = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };
  return String(text || "").replace(/&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);/g, (entity, body) => {
    if (body[0] === "#") {
      const code = body[1] === "x" || body[1] === "X"
        ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10);
      return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : entity;
    }
    return Object.prototype.hasOwnProperty.call(named, body) ? named[body] : entity;
  });
}

function resolveUrl(base, ref) {
  ref = htmlUnescape(String(ref || "")).trim().replace(/\\\//g, "/");
  if (ref === "") {
    return "";
  }
  if (ref.startsWith("//")) {
    return "https:" + ref;
  }
  if (/^https?:\/\//i.test(ref)) {
    return ref;
  }
  try {
    return host.resolveUrl(base, ref);
  } catch (error) {
    return ref;
  }
}

function htmlTree(body) {
  if (body.length > 6 << 20) {
    throw new Error("花都影视页面过大");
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

function htmlText(root) {
  const parts = [];
  for (const node of htmlNodes(root, (n) => n.tag === undefined && typeof n.text === "string")) {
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

function challengePage(body) {
  const head = String(body || "").slice(0, 4096).toLowerCase();
  return head.includes("just a moment") || head.includes("cf-chl") ||
    head.includes("challenge-platform") || head.includes("attention required");
}

function fetchPage(path) {
  if (/^https?:\/\//i.test(path)) {
    throw new Error("花都影视只请求本站页面");
  }
  const bases = [siteBaseUrl, siteMirrorUrl];
  let lastError = null;
  for (const base of bases) {
    const url = base + path;
    let response;
    try {
      response = host.fetch({
        url,
        headers: { "User-Agent": userAgent, Referer: base + "/" },
        followRedirects: true,
        direct: true,
        timeoutMs: 20000,
      });
    } catch (error) {
      lastError = error;
      continue;
    }
    const body = String((response && response.body) || "");
    if (body.trim() === "" || challengePage(body)) {
      lastError = new Error("花都影视页面内容异常，请稍后重试或更换网络");
      continue;
    }
    return { body, url: String((response && response.url) || url) };
  }
  throw lastError || new Error("花都影视无法连接");
}

function fetchRaw(url) {
  let lastError = null;
  for (let attempt = 0; attempt < 3; attempt++) {
    let response;
    try {
      response = host.fetch({
        url,
        headers: { "User-Agent": userAgent, Referer: siteBaseUrl + "/" },
        followRedirects: true,
        direct: true,
        timeoutMs: 20000,
      });
    } catch (error) {
      lastError = error;
      continue;
    }
    const body = String((response && response.body) || "");
    if (body.trim() === "" || challengePage(body)) {
      lastError = new Error("花都影视页面内容异常，请稍后重试或更换网络");
      continue;
    }
    return { body, url: String((response && response.url) || url) };
  }
  throw lastError || new Error("花都影视无法连接");
}

function categoryNameOf(category) {
  for (const entry of allCategories) {
    if (entry.id === category) {
      return entry.name;
    }
  }
  return "视频";
}

function categoryPath(category, page) {
  if (category === "") {
    category = "show:zhongziwuma";
  }
  const splitAt = category.indexOf(":");
  const kind = category.slice(0, splitAt);
  const slug = category.slice(splitAt + 1);
  if (kind === "type") {
    return "/vodtype/" + slug + (page > 1 ? "-" + page : "") + ".html";
  }
  if (page > 1) {
    return "/vodshow/" + slug + "--------" + page + "---.html";
  }
  return "/vodshow/" + slug + "-----------.html";
}

function searchPath(query, page) {
  const escaped = encodeURIComponent(query);
  if (page > 1) {
    return "/vodsearch/" + escaped + "----------" + page + "---.html";
  }
  return "/vodsearch/-------------.html?wd=" + escaped;
}

function validCategory(category) {
  if (category === "") {
    return true;
  }
  return allCategories.some((entry) => entry.id === category);
}

function cardContainer(anchor) {
  let node = anchor;
  for (let depth = 0; depth < 5 && node; depth++) {
    const images = htmlNodes(node, tagged("img"));
    if (images.length > 0 && htmlText(node).length > 0) {
      return node;
    }
    node = node.parent;
  }
  return anchor.parent || anchor;
}

function cardImage(container) {
  for (const image of htmlNodes(container, tagged("img"))) {
    const source = firstNonEmpty(
      htmlAttr(image, "data-src"), htmlAttr(image, "data-original"), htmlAttr(image, "src"));
    if (source !== "" && !source.startsWith("data:")) {
      return { url: source, alt: htmlAttr(image, "alt").trim() };
    }
  }
  return { url: "", alt: "" };
}

function parseCards(document, base, categoryName) {
  const byId = {};
  const order = [];
  for (const anchor of htmlNodes(document, tagged("a"))) {
    const href = htmlAttr(anchor, "href");
    const match = href.match(detailPattern);
    if (!match) {
      continue;
    }
    const sourceId = match[1];
    if (!byId[sourceId]) {
      byId[sourceId] = { sourceId, title: "", cover: "", badge: "", date: "", views: "" };
      order.push(sourceId);
    }
    const entry = byId[sourceId];
    const container = cardContainer(anchor);
    const image = cardImage(container);
    if (entry.cover === "" && image.url !== "") {
      entry.cover = resolveUrl(base, image.url);
    }
    if (image.alt !== "" && entry.altTitle === undefined) {
      entry.altTitle = image.alt;
    }
    const anchorText = htmlText(anchor).replace(/\s+/g, " ").trim();
    if (anchorText.length >= 2 && !/^\d{1,2}:\d{2}(:\d{2})?$/.test(anchorText) &&
        !anchorText.includes("👍") && !anchorText.includes("👀") &&
        Array.from(anchorText).length > Array.from(entry.title || "").length) {
      entry.title = anchorText;
    }
    if (container) {
      const text = htmlText(container);
      if (entry.badge === "") {
        const duration = text.match(
          /\d{1,2}:\d{2}:\d{2}|\d{1,3}\s*分钟|更新至\s*\d+\s*集?|全\s*\d+\s*集/);
        if (duration) {
          entry.badge = duration[0].replace(/\s+/g, "");
        }
      }
      if (entry.date === "") {
        const date = text.match(/\d{4}-\d{2}-\d{2}/);
        if (date) {
          entry.date = date[0];
        }
      }
    }
  }
  const items = [];
  for (const sourceId of order) {
    const entry = byId[sourceId];
    entry.title = firstNonEmpty(entry.altTitle, entry.title);
    if (entry.title === "") {
      continue;
    }
    items.push({
      id: host.dramaId(sourceId),
      source: host.source,
      sourceId,
      title: truncate(entry.title, 512),
      name: truncate(entry.title, 512),
      cover: entry.cover,
      coverUrl: entry.cover,
      channelName: channel,
      categoryName,
      badge: entry.badge,
      remark: entry.badge,
      onlineDate: entry.date,
      totalEpisode: 1,
      episodeCount: 1,
    });
    if (items.length >= 200) {
      break;
    }
  }
  return items;
}

function hasMorePages(document, page) {
  let maxPage = 0;
  for (const anchor of htmlNodes(document, tagged("a"))) {
    const href = htmlAttr(anchor, "href");
    if (!/\/(?:vodshow|vodtype|vodsearch)\//.test(href)) {
      continue;
    }
    if (htmlText(anchor) === "下一页") {
      return true;
    }
    const paged = href.match(/(\d{1,5})-{3}\.html/) || href.match(/-(\d{1,5})\.html/);
    if (paged) {
      maxPage = Math.max(maxPage, parseInt(paged[1], 10));
    }
  }
  return maxPage > page;
}

function fetchCatalog(path, categoryName) {
  const pageResult = fetchPage(path);
  const document = htmlTree(pageResult.body);
  return { document, pageResult, items: parseCards(document, pageResult.url, categoryName) };
}

function sectionByHeading(document, headingText) {
  const headings = htmlNodes(document, (node) =>
    ["h1", "h2", "h3", "h4", "strong", "span"].includes(node.tag));
  for (const node of headings) {
    const text = htmlText(node).replace(/\s+/g, "");
    if (!text.includes(headingText) || Array.from(text).length > 10) {
      continue;
    }
    let current = node;
    let fallback = null;
    for (let depth = 0; depth < 6 && current; depth++) {
      current = current.parent;
      if (!current) {
        break;
      }
      const anchors = htmlNodes(current, tagged("a")).filter((anchor) =>
        detailPattern.test(htmlAttr(anchor, "href")));
      if (anchors.length >= 2) {
        return current;
      }
      if (fallback === null && anchors.length === 1) {
        fallback = current;
      }
    }
    if (fallback) {
      return fallback;
    }
  }
  return null;
}

function fetchHomeHot(page) {
  if (page > 1) {
    return { items: [], hasMore: false };
  }
  const pageResult = fetchPage("/");
  const document = htmlTree(pageResult.body);
  const section = sectionByHeading(document, "今日热播") || document;
  const items = parseCards(section, pageResult.url, "今日热播").slice(0, 20);
  return { items, hasMore: false };
}

function cleanTitle(raw) {
  let text = String(raw || "").replace(/\s+/g, " ").trim();
  if (text.startsWith("《") && text.includes("》")) {
    text = text.slice(1, text.indexOf("》")).trim();
  }
  text = text.replace(/详情介绍.*$/, "").replace(/[-_|].*花都影视.*$/, "")
    .replace(/《/g, "").replace(/》/g, "").trim();
  return text;
}

function detailTitle(document, metadata, sourceId) {
  for (const node of htmlNodes(document, tagged("h1", "h2"))) {
    const text = cleanTitle(htmlText(node));
    if (text !== "") {
      return text;
    }
  }
  const fromMeta = cleanTitle(firstNonEmpty(metadata["og:title"], metadata["twitter:title"]));
  if (fromMeta !== "") {
    return fromMeta;
  }
  for (const node of htmlNodes(document, tagged("title"))) {
    const text = cleanTitle(htmlText(node));
    if (text !== "") {
      return text;
    }
  }
  for (const image of htmlNodes(document, tagged("img"))) {
    const source = firstNonEmpty(
      htmlAttr(image, "data-src"), htmlAttr(image, "data-original"), htmlAttr(image, "src"));
    if (/upload\/vod\//.test(source)) {
      const text = cleanTitle(htmlAttr(image, "alt"));
      if (text !== "") {
        return text;
      }
    }
  }
  let best = "";
  for (const anchor of htmlNodes(document, tagged("a"))) {
    const match = htmlAttr(anchor, "href").match(detailPattern);
    if (!match || match[1] !== String(sourceId)) {
      continue;
    }
    const text = cleanTitle(htmlText(anchor));
    if (text !== "" && !text.includes("👍") && !text.includes("👀") &&
        Array.from(text).length > Array.from(best).length) {
      best = text;
    }
  }
  return best;
}

function labeledValue(text, labels) {
  for (const label of labels) {
    const match = text.match(new RegExp(label + "[：:]\\s*([^\\s]{1,60})"));
    if (match) {
      return match[1].trim();
    }
  }
  return "";
}

function base64DecodeText(input) {
  const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  const cleaned = String(input || "").replace(/[^A-Za-z0-9+/=]/g, "");
  const bytes = [];
  let buffer = 0;
  let bits = 0;
  for (const character of cleaned) {
    if (character === "=") {
      break;
    }
    const value = alphabet.indexOf(character);
    if (value < 0) {
      continue;
    }
    buffer = (buffer << 6) | value;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      bytes.push((buffer >> bits) & 0xff);
    }
  }
  let percent = "";
  for (const byte of bytes) {
    percent += "%" + byte.toString(16).padStart(2, "0");
  }
  try {
    return decodeURIComponent(percent);
  } catch (error) {
    return bytes.map((byte) => String.fromCharCode(byte)).join("");
  }
}

function unescapeUrl(value) {
  let text = String(value || "").replace(/\\\//g, "/").trim();
  text = text.replace(/%u([0-9a-fA-F]{4})/g, (whole, hex) =>
    String.fromCharCode(parseInt(hex, 16)));
  try {
    return decodeURIComponent(text);
  } catch (error) {
    return text;
  }
}

function decodePlayerUrl(raw, encrypt) {
  const text = String(raw || "").replace(/\\\//g, "/").trim();
  if (text === "") {
    return "";
  }
  if (String(encrypt) === "2") {
    return unescapeUrl(base64DecodeText(text));
  }
  if (String(encrypt) === "1") {
    return unescapeUrl(text);
  }
  if (/^https?:\/\//i.test(text)) {
    return text;
  }
  return unescapeUrl(text);
}

function configField(block, name) {
  const match = block.match(
    new RegExp("[\"']" + name + "[\"']\\s*:\\s*[\"']([^\"']*)[\"']"));
  return match ? match[1] : "";
}

function playerConfig(body) {
  let at = body.indexOf("player_data");
  if (at < 0) {
    at = body.indexOf("player_aaaa");
  }
  if (at < 0) {
    return null;
  }
  const start = body.indexOf("{", at);
  const end = body.indexOf("}", start);
  if (start < 0 || end < 0) {
    return null;
  }
  const block = body.slice(start, end + 1);
  const encryptMatch = block.match(/["']encrypt["']\s*:\s*["']?(\d+)["']?/);
  return {
    url: configField(block, "url"),
    encrypt: encryptMatch ? encryptMatch[1] : "0",
    parse: configField(block, "parse"),
    from: configField(block, "from"),
  };
}

function looksLikeMedia(address) {
  return /\.(?:m3u8|mp4)(?:[?#]|$)/i.test(address);
}

function hostnameOf(address) {
  const match = String(address || "").match(/^https?:\/\/([^/]+)/i);
  return match ? match[1] : "";
}

module.exports = {
  validCategory,

  categories() {
    return allCategories.map((entry) => ({ id: entry.id, name: entry.name }));
  },

  catalogPage(page, category) {
    if (!validCategory(category)) {
      throw new Error("花都影视没有分类 " + category);
    }
    if (category === "home:hot") {
      return fetchHomeHot(page);
    }
    const result = fetchCatalog(categoryPath(category, page), categoryNameOf(category));
    return { items: result.items, hasMore: hasMorePages(result.document, page) };
  },

  search(page, query) {
    query = String(query || "").trim();
    if (query === "" || Array.from(query).length > 64) {
      throw new Error("花都影视搜索关键词无效");
    }
    const result = fetchCatalog(searchPath(query, page), "搜索");
    return { items: result.items, hasMore: hasMorePages(result.document, page) };
  },

  detail(sourceId) {
    if (!/^\d{1,12}$/.test(String(sourceId || ""))) {
      throw new Error("花都影视视频 ID 无效");
    }
    const path = "/voddetail" + sourceId + ".html";
    const pageResult = fetchPage(path);
    const document = htmlTree(pageResult.body);
    const metadata = metadataOf(document);
    let title = detailTitle(document, metadata, sourceId);
    if (title === "") {
      title = "花都影视 " + sourceId;
    }
    let cover = firstNonEmpty(metadata["og:image"], metadata["twitter:image"]);
    if (cover === "") {
      for (const image of htmlNodes(document, tagged("img"))) {
        const source = firstNonEmpty(
          htmlAttr(image, "data-src"), htmlAttr(image, "data-original"), htmlAttr(image, "src"));
        if (/upload\/vod\//.test(source)) {
          cover = source;
          break;
        }
      }
    }
    cover = cover === "" ? "" : resolveUrl(pageResult.url, cover);
    const fullText = htmlText(document);
    const tags = [];
    for (const anchor of htmlNodes(document, tagged("a"))) {
      if (!/\/vodsearch\//.test(htmlAttr(anchor, "href"))) {
        continue;
      }
      const text = htmlText(anchor);
      if (text !== "" && !tags.includes(text) && Array.from(text).length <= 24) {
        tags.push(text);
      }
      if (tags.length >= 16) {
        break;
      }
    }
    const chapters = [];
    const seen = new Set();
    for (const anchor of htmlNodes(document, tagged("a"))) {
      const href = htmlAttr(anchor, "href");
      const match = href.match(playPattern);
      if (!match || match[1] !== String(sourceId)) {
        continue;
      }
      const key = match[2] + "-" + match[3];
      const anchorText = htmlText(anchor);
      if (seen.has(key)) {
        const existing = chapters.find((item) => item.id === host.chapterId(sourceId, key));
        if (existing && existing.title.startsWith("第 ") &&
            anchorText !== "" && Array.from(anchorText).length <= 12) {
          existing.title = anchorText;
        }
        continue;
      }
      seen.add(key);
      const episode = parseInt(match[3], 10);
      const playUrl = resolveUrl(pageResult.url, href);
      const chapterTitle = anchorText !== "" && Array.from(anchorText).length <= 12
        ? anchorText : "第 " + episode + " 集";
      chapters.push({
        id: host.chapterId(sourceId, key),
        source: host.source,
        title: chapterTitle,
        currentEpisode: episode,
        videoUrl: playUrl,
        pageUrl: playUrl,
        referer: pageResult.url,
      });
    }
    chapters.sort((a, b) => a.currentEpisode - b.currentEpisode);
    if (chapters.length === 0) {
      const playUrl = siteBaseUrl + "/vodplay/" + sourceId + "-1-1.html";
      chapters.push({
        id: host.chapterId(sourceId, "1-1"),
        source: host.source,
        title: "第 1 集",
        currentEpisode: 1,
        videoUrl: playUrl,
        pageUrl: playUrl,
        referer: pageResult.url,
      });
    }
    const drama = {
      id: host.dramaId(sourceId),
      source: host.source,
      sourceId: String(sourceId),
      title: truncate(title, 512),
      name: truncate(title, 512),
      desc: firstNonEmpty(metadata["og:description"], metadata["description"], title),
      intro: firstNonEmpty(metadata["og:description"], metadata["description"], title),
      cover,
      coverUrl: cover,
      channelName: channel,
      categoryName: labeledValue(fullText, ["分类"]) || "视频",
      onlineDate: (fullText.match(/\d{4}-\d{2}-\d{2}/) || [""])[0],
      tags,
      totalEpisode: chapters.length,
      episodeCount: chapters.length,
    };
    return { drama, chapters };
  },

  resolveMedia(task) {
    const chapter = task.chapter || {};
    const playUrl = firstNonEmpty(chapter.pageUrl, chapter.videoUrl, chapter.referer);
    if (!/\/vodplay\/\d+-\d+-\d+\.html/.test(playUrl)) {
      throw new Error("花都影视播放分集信息无效，请刷新详情");
    }
    const visited = [];
    const failedHosts = [];
    const queue = [playUrl];
    while (queue.length > 0 && visited.length < 6) {
      const current = queue.shift();
      if (visited.includes(current)) {
        continue;
      }
      visited.push(current);
      let pageResult;
      try {
        pageResult = fetchRaw(current);
      } catch (error) {
        const hostName = hostnameOf(current);
        if (hostName !== "" && !failedHosts.includes(hostName)) {
          failedHosts.push(hostName);
        }
        continue;
      }
      const body = pageResult.body;
      const media = [];
      const pages = [];
      const addMedia = (address) => {
        if (address && looksLikeMedia(address) && !media.includes(address)) {
          media.push(address);
        }
      };
      const addPage = (address) => {
        if (address && /^https?:\/\//i.test(address) && !looksLikeMedia(address) &&
            !pages.includes(address)) {
          pages.push(address);
        }
      };
      const config = playerConfig(body);
      if (config && config.url !== "") {
        const decoded = decodePlayerUrl(config.url, config.encrypt);
        if (looksLikeMedia(decoded)) {
          addMedia(decoded);
        } else if (decoded !== "") {
          if (config.parse !== "") {
            addPage(config.parse + encodeURIComponent(decoded));
          }
          addPage(resolveUrl(current, decoded));
        }
      }
      for (const match of body.matchAll(/["']url["']\s*:\s*["']([^"']+)["']/g)) {
        const raw = match[1];
        addMedia(decodePlayerUrl(raw, "1"));
        addMedia(decodePlayerUrl(raw, "2"));
        const plain = raw.replace(/\\\//g, "/");
        if (/^https?:\/\//i.test(plain)) {
          addMedia(plain);
        }
      }
      for (const raw of body.match(mediaPattern) || []) {
        addMedia(raw.replace(/\\\//g, "/"));
      }
      for (const address of media) {
        try {
          return host.prepareWebMedia({ url: address, referer: current }, channel);
        } catch (error) {
          return { url: address, referer: current };
        }
      }
      for (const address of pages) {
        queue.push(address);
      }
      const document = htmlTree(body);
      for (const frame of htmlNodes(document, tagged("iframe"))) {
        const source = htmlAttr(frame, "src");
        if (source !== "") {
          queue.push(resolveUrl(current, source));
        }
      }
      for (const raw of body.match(/<iframe[^>]+src=["']([^"']+)["']/gi) || []) {
        const inner = raw.match(/src=["']([^"']+)["']/i);
        if (inner) {
          queue.push(resolveUrl(current, htmlUnescape(inner[1])));
        }
      }
    }
    let message = "花都影视播放页里未解析到播放地址";
    if (failedHosts.length > 0) {
      message += "（这些页面没打开：" + failedHosts.join("、") + "）";
    }
    throw new Error(message);
  },
};
