// E-Hentai / ExHentai · i短剧 idj1 漫画插件
const EH_BASE = 'https://e-hentai.org';
const EX_BASE = 'https://exhentai.org';
const LOGIN_URL = 'https://forums.e-hentai.org/index.php?act=Login&CODE=00';

function clean(t) { return String(t || '').replace(/\s+/g, ' ').trim(); }

function siteMode() {
  const s = String(host.settings.site || '');
  if (s.includes('ExHentai')) return 'ex';
  if (s.includes('E-Hentai')) return 'eh';
  return 'auto';
}

function catMask() {
  const f = String(host.settings.f_cats || '');
  if (f.includes('Manga')) return '1017';
  if (f.includes('Non-H')) return '256';
  return '';
}

function isSadPandaOrLogin(res) {
  const url = String((res && res.url) || '');
  const body = String((res && res.body) || '');
  if (/forums\.e-hentai\.org\/index\.php\?act=Login/i.test(url)) return true;
  if (/This page requires you to log on|You are not logged in|Sad Panda/i.test(body)) return true;
  if (url.startsWith(EX_BASE) && body.length < 300 && !/<html/i.test(body)) return true;
  return false;
}

async function fetchEH(path, opts = {}) {
  const mode = siteMode();
  const requireAuth = Boolean(opts && opts.requireAuth);
  const preferEx = mode === 'ex' || (mode === 'auto' && Boolean(host.storage.get('exOK')));
  const bases = mode === 'eh' ? [EH_BASE] : (mode === 'ex' ? [EX_BASE] : (preferEx ? [EX_BASE, EH_BASE] : [EH_BASE]));

  for (const base of bases) {
    const res = await host.http.request({
      url: base + path,
      headers: { Referer: base + '/' },
      timeout: 20000
    });
    if (res.status === 404) throw host.error('E_NOT_FOUND', '画廊不存在');
    if (isSadPandaOrLogin(res)) {
      if (base === EX_BASE) host.storage.remove('exOK');
      if (requireAuth || mode === 'ex') throw host.error('E_LOGIN_REQUIRED', LOGIN_URL);
      continue;
    }
    if (res.status >= 200 && res.status < 300) {
      if (base === EX_BASE) host.storage.set('exOK', 1);
      return { res, doc: host.html.parse(res.body, res.url), base };
    }
    throw host.error('E_HTTP', base + ' 返回 HTTP ' + res.status);
  }
  throw host.error('E_LOGIN_REQUIRED', LOGIN_URL);
}

function parseGalleries(doc, base) {
  const items = [], seen = {};
  const links = doc.select('table.itg a[href*="/g/"], div.gl1t a[href*="/g/"]');
  for (const a of links) {
    const href = a.attr('href') || '';
    const m = href.match(/\/g\/(\d+)\/([0-9a-f]+)/i);
    if (!m) continue;
    const id = m[1] + '/' + m[2];
    if (seen[id]) continue;
    const titleEl = a.selectFirst('.glink');
    const title = clean(titleEl ? titleEl.text() : a.text());
    if (!title) continue;
    seen[id] = 1;
    // Find sibling/ancestor row to grab cover & tags
    let cover = '';
    const row = a.selectFirst('img');
    if (row) cover = row.attr('data-src') || row.attr('src') || '';
    items.push({ id, title, cover, tags: [], remarks: '' });
  }
  // Enrich covers/tags/remarks from rows (Compact/Extended/Thumbnail)
  const byId = {};
  for (const it of items) byId[it.id] = it;
  for (const box of doc.select('table.itg tr, div.gl1t')) {
    const a = box.selectFirst('a[href*="/g/"]');
    if (!a) continue;
    const m = (a.attr('href') || '').match(/\/g\/(\d+)\/([0-9a-f]+)/i);
    if (!m) continue;
    const it = byId[m[1] + '/' + m[2]];
    if (!it) continue;
    if (!it.cover) {
      const img = box.selectFirst('.glthumb img, .gl3t img, img[data-src], img');
      if (img) it.cover = img.attr('data-src') || img.attr('src') || '';
    }
    const cat = box.selectFirst('.cn, .cs');
    if (cat && !it.remarks) it.remarks = clean(cat.text());
    const tags = box.select('.gt, .gtl').map(t => clean(t.attr('title') || t.text())).filter(Boolean);
    if (tags.length) it.tags = tags.slice(0, 15);
  }
  return items;
}

function hasNext(doc, page) {
  return Boolean(doc.selectFirst('#unext[href], a#dnext[href], .ptt td.ptds + td a[href]')) || doc.select('a[href*="next="], a[href*="page="]').some(a => (a.attr('href') || '').includes('page=' + page));
}

function parseGalleryID(raw) {
  const m = String(raw || '').match(/(\d+)\/([0-9a-f]+)/i);
  if (!m) throw host.error('E_NOT_FOUND', '无效的画廊 id');
  return { gid: m[1], token: m[2] };
}

function extractPageURLs(doc) {
  const out = [], seen = {};
  for (const a of doc.select('#gdt a[href*="/s/"]')) {
    const u = String(a.attr('href') || '').trim();
    if (/\/s\/[0-9a-f]+\/\d+-\d+/i.test(u) && !seen[u]) {
      seen[u] = 1;
      out.push(u);
    }
  }
  return out;
}

const CATEGORIES = [
  ['latest', '最新', false],
  ['popular', '热门', true],
  ['my:fav', '我的收藏', false],
  ['my:watched', '关注', false],
  ['cat:doujinshi', '同人志', false],
  ['cat:manga', '漫画', false],
  ['cat:artistcg', '画师CG', false],
  ['cat:cosplay', 'Cosplay', false]
].map(([id, name, isRank]) => ({ id, name, isRank }));

const CAT_MASKS = {
  doujinshi: '1021',
  manga: '1019',
  artistcg: '1015',
  cosplay: '959'
};

export default {
  async home() {
    const mask = catMask();
    const q = mask ? '?f_cats=' + mask : '/';
    const { doc, base } = await fetchEH(q);
    return { categories: CATEGORIES, items: parseGalleries(doc, base), hasMore: hasNext(doc, 1) };
  },

  async category({ id, page = 1 }) {
    const p0 = Math.max(0, Number(page) - 1);
    let path = '/';
    let requireAuth = false;
    if (id === 'popular') {
      if (p0 > 0) return { items: [], hasMore: false };
      path = '/popular';
    } else if (id === 'my:fav') {
      path = '/favorites.php?page=' + p0;
      requireAuth = true;
    } else if (id === 'my:watched') {
      path = '/watched?page=' + p0;
      requireAuth = true;
    } else if (id.startsWith('cat:')) {
      const m = CAT_MASKS[id.slice(4)] || '';
      path = '/?page=' + p0 + (m ? '&f_cats=' + m : '');
    } else {
      const mask = catMask();
      path = '/?page=' + p0 + (mask ? '&f_cats=' + mask : '');
    }
    const { doc, base } = await fetchEH(path, { requireAuth });
    const items = parseGalleries(doc, base);
    return { items, hasMore: items.length > 0 && hasNext(doc, page) };
  },

  async search({ keyword, page = 1 }) {
    const p0 = Math.max(0, Number(page) - 1);
    const kw = clean(keyword);
    const mask = catMask();
    const path = '/?page=' + p0 + '&f_search=' + encodeURIComponent(kw) + (mask ? '&f_cats=' + mask : '');
    const { doc, base } = await fetchEH(path);
    const items = parseGalleries(doc, base);
    return { items, hasMore: items.length > 0 && hasNext(doc, page) };
  },

  async detail({ id }) {
    const { gid, token } = parseGalleryID(id);
    const { doc, res } = await fetchEH('/g/' + gid + '/' + token + '/');
    const gn = doc.selectFirst('h1#gn');
    const gj = doc.selectFirst('h1#gj');
    const title = clean((gj && gj.text()) || (gn && gn.text())) || id;
    let cover = '';
    const gd1 = doc.selectFirst('#gd1 div');
    if (gd1) {
      const m = String(gd1.attr('style') || '').match(/url\((['"]?)(https?:\/\/[^'")]+)\1\)/i);
      if (m) cover = m[2];
    }
    const authorEl = doc.selectFirst('#gdn a');
    const tags = [...new Set(doc.select('#taglist a').map(a => clean(a.text())).filter(Boolean))];
    let desc = '';
    for (const row of doc.select('#gdd tr')) {
      const t = clean(row.text());
      if (t) desc += (desc ? ' · ' : '') + t;
    }
    return {
      title,
      cover,
      desc,
      author: authorEl ? clean(authorEl.text()) : '',
      tags: tags.slice(0, 30),
      status: 'completed',
      chapters: [{ id: gid + '/' + token, name: '全1话' }]
    };
  },

  async pages({ chapterId }) {
    const { gid, token } = parseGalleryID(chapterId);
    const { doc } = await fetchEH('/g/' + gid + '/' + token + '/?p=0');
    const urls = extractPageURLs(doc);
    let maxP = 0;
    for (const a of doc.select('table.ptt a[href*="?p="], table.ptt a[href*="&p="]')) {
      const m = (a.attr('href') || '').match(/[?&]p=(\d+)/);
      if (m) maxP = Math.max(maxP, Number(m[1]));
    }
    const cap = Math.min(maxP, 24);
    for (let p = 1; p <= cap; p += 1) {
      const { doc: d2 } = await fetchEH('/g/' + gid + '/' + token + '/?p=' + p);
      for (const u of extractPageURLs(d2)) {
        if (!urls.includes(u)) urls.push(u);
      }
    }
    if (!urls.length) throw host.error('E_PARSE', '画廊里没有找到图片页链接');
    return {
      images: urls.map(url => ({ url, transform: { type: 'resolve' } }))
    };
  },

  async resolveImage({ url }) {
    const u = String(url || '');
    const m = u.match(/^(https?:\/\/[^/]+)(\/s\/[0-9a-f]+\/\d+-\d+)/i);
    if (!m) throw host.error('E_NOT_FOUND', '无效的 E-Hentai 图片页地址');
    const res = await host.http.request({
      url: u,
      headers: { Referer: m[1] + '/' },
      timeout: 20000
    });
    if (isSadPandaOrLogin(res)) throw host.error('E_LOGIN_REQUIRED', LOGIN_URL);
    const doc = host.html.parse(res.body, res.url);
    const img = doc.selectFirst('img#img') || doc.selectFirst('#i3 img');
    const src = img ? String(img.attr('src') || '').trim() : '';
    if (!/^https?:\/\//i.test(src)) throw host.error('E_PARSE', '未能解析图片真实地址');
    return { url: src, headers: { Referer: u } };
  }
};
