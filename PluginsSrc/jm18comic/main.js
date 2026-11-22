// 18comic（禁漫天堂）· i短剧 idj1 漫画插件
// - 镜像：设置里可选；「自动」时依次尝试上次可用的镜像 → 内置镜像 → 发布页（jmcomicgo.org）上列出的、且已在白名单内的域名。
// - Cloudflare：插件声明了 cloudflare 权限，宿主在本插件独立的隐藏 WebView 里过验证，cookie 只进本插件。
// - 图片分段打乱：按公开的 JM 算法算出分段数，交给宿主原生还原（transform: stripes）。
const MIRRORS = ['18comic.ink', '18comic.vip', 'jmcomic-zzz.one', 'jmcomic-zzz.org', 'comic18j-nini.com', 'comic18j-nico.site', 'comic18j-ada.work'];
const PUBLISH = 'https://jmcomicgo.org/';
const SCRAMBLE_DEFAULT = 220980;

function setting() { const m = (host.settings.mirror || '').trim(); return m && m !== '自动' ? m : ''; }
function candidates() {
  const fixed = setting();
  if (fixed) return [fixed];
  const last = host.storage.get('mirror');
  const list = (host.storage.get('discovered') || []).concat(MIRRORS);
  return (last ? [last] : []).concat(list.filter(d => d !== last)).filter((d, i, a) => a.indexOf(d) === i);
}
function looksOK(res) {
  return res.status >= 200 && res.status < 300 && isSite(res.body) && !/<title>\s*Just a moment|_cf_chl_opt/.test(res.body);
}
function isSite(body) { return /禁漫|18comic|jmcomic/i.test(String(body || '')); 
}
function hasCredentials() {
  return Boolean(String(host.settings.username || '').trim() && String(host.settings.password || ''));
}
function isLoginPage(res) {
  const url = String((res && res.url) || '');
  const body = String((res && res.body) || '');
  if (/^https?:\/\/[^/]+\/login(?:[?#]|$)/i.test(url)) return true;
  if ((res && (res.status === 401 || res.status === 403)) && isSite(body)) return true;
  if (/<title>[^<]*(?:會員登錄|会员登录|會員登入|会员登入|Login)[^<]*<\/title>/i.test(body)) return true;
  return false;
}
function needsFavAuth(res) {
  const body = String((res && res.body) || '');
  if (/href="\/logout"/i.test(body)) return false;
  if (/暫無收藏|暂无收藏|目前沒有收藏|沒有收藏/i.test(body)) return false;
  const doc = host.html.parse(body, res.url);
  if (doc.select('div.list-col').length || doc.select('a[href^="/album/"] img').length) return false;
  return true;
}

async function tryAutoLogin(base) {
  if (!hasCredentials()) return false;
  const username = String(host.settings.username || '').trim();
  const password = String(host.settings.password || '');
  try {
    const res = await host.http.request({
      url: base + '/login',
      method: 'POST',
      bodyType: 'form',
      body: {
        username,
        password,
        submit_login: '1',
        login_remember: 'on',
        id_remember: '1'
      },
      headers: {
        Referer: base + '/login',
        'X-Requested-With': 'XMLHttpRequest'
      },
      timeout: 15000
    });
    const text = String(res.body || '').trim();
    if (text.startsWith('{')) {
      try {
        const data = JSON.parse(text);
        if (Number(data.status) === 1) {
          host.log('自动登录成功');
          return true;
        }
        host.log('自动登录失败：' + (data.errors || data.msg || ('status=' + data.status)));
        return false;
      } catch (_) {}
    }
    if (res.status >= 200 && res.status < 400 && !isLoginPage(res)) {
      host.log('自动登录完成');
      return true;
    }
    host.log('自动登录未成功（HTTP ' + res.status + '）');
    return false;
  } catch (e) {
    host.log('自动登录异常：' + e.message);
    return false;
  }
}

async function discover() {
  try {
    const res = await host.http.request({ url: PUBLISH, timeout: 10000, cloudflare: 'off' });
    const found = [];
    for (const m of String(res.body).matchAll(/\b((?:[a-z0-9-]+\.)+[a-z]{2,})\b/gi)) {
      const d = m[1].toLowerCase();
      if (/googletagmanager|gmail|discord|t\.me|jm-uu|jm365|jmcomicgo|jmcomictt/.test(d) || found.includes(d)) continue;
      if (host.http.allowed('https://' + d + '/')) found.push(d);
      else host.log('发布页上的新域名不在白名单，需要在插件详情里手动添加：' + d);
    }
    if (found.length) host.storage.set('discovered', found);
    return found;
  } catch (e) { host.log('发布页读取失败', e.message); return []; }
}

/** GET path on a working mirror; returns { res, base }. */
async function fetchPage(path, opts = {}) {
  let lastErr = null;
  const tried = {};
  const requireAuth = Boolean(opts && opts.requireAuth);
  const checkAuth = (res) => isLoginPage(res) || (requireAuth && needsFavAuth(res));
  const attempt = async (list) => {
    for (const d of list) {
      if (tried[d]) continue;
      tried[d] = 1;
      const base = 'https://' + d;
      try {
        let res = await host.http.request({ url: base + path, headers: { Referer: base + '/' }, timeout: 15000 });
        if (res.status === 404 && isSite(res.body)) throw host.error('E_NOT_FOUND', '页面不存在：' + path);
        if (checkAuth(res)) {
          if (await tryAutoLogin(base)) {
            res = await host.http.request({ url: base + path, headers: { Referer: base + '/' }, timeout: 15000 });
          }
          if (checkAuth(res)) throw host.error('E_LOGIN_REQUIRED', base + '/login');
        }
        if (looksOK(res)) { if (!setting()) host.storage.set('mirror', d); return { res, base }; }
        lastErr = host.error('E_HTTP', d + ' 返回 HTTP ' + res.status);
      } catch (e) {
        if (e.code === 'E_NOT_FOUND' || e.code === 'E_LOGIN_REQUIRED') throw e;
        lastErr = e;
        host.log(d + ' 不可用：' + (e.code || '') + ' ' + e.message);
      }
    }
    return null;
  };
  const r = (await attempt(candidates())) || (setting() ? null : await attempt(await discover()));
  if (r) return r;
  throw lastErr || host.error('E_HTTP', '所有镜像都不可用');
}
async function getDoc(path, opts) { const { res, base } = await fetchPage(path, opts); return { doc: host.html.parse(res.body, res.url), res, body: res.body, base }; }

function abs(base, u) {
  if (!u) return '';
  u = String(u).trim();
  if (u.startsWith('//')) return 'https:' + u;
  if (u.startsWith('/')) return base + u;
  return u.replace(/^http:\/\//, 'https://');
}
function clean(t) { return String(t || '').replace(/\s+/g, ' ').trim(); }

function parseCards(doc, base) {
  const items = [], seen = {};
  for (const col of doc.select('div.list-col')) {
    const a = col.selectFirst('a[href^="/album/"]');
    if (!a) continue;
    const m = a.attr('href').match(/^\/album\/(\d+)/);
    if (!m || seen[m[1]]) continue;
    seen[m[1]] = 1;
    const img = a.selectFirst('img');
    const titleEl = col.selectFirst('.video-title');
    const cat = col.selectFirst('.label-category');
    items.push({
      id: m[1],
      title: clean((img && (img.attr('title') || img.attr('alt'))) || (titleEl ? titleEl.text() : '')),
      cover: img ? abs(base, img.attr('data-original') || img.attr('src')) : '',
      remarks: cat ? clean(cat.text()) : '',
      tags: col.select('.tags a.tag, a.tag').map(t => clean(t.text())).filter(Boolean).slice(0, 20)
    });
  }
  return items.filter(i => i.title);
}
function parseFavoriteFallback(doc, base) {
  const items = [], seen = {};
  for (const a of doc.select('a[href^="/album/"]')) {
    const m = a.attr('href').match(/^\/album\/(\d+)/);
    if (!m || seen[m[1]]) continue;
    const img = a.selectFirst('img');
    if (!img) continue;
    seen[m[1]] = 1;
    const title = clean(img.attr('title') || img.attr('alt') || a.attr('title') || a.text());
    if (!title) continue;
    items.push({
      id: m[1],
      title,
      cover: abs(base, img.attr('data-original') || img.attr('src')),
      remarks: '',
      tags: []
    });
  }
  return items;
}
function hasNext(doc, page) {
  return doc.select('a.prevnext').some(a => a.attr('href').includes('page=' + (page + 1)));
}

const CATEGORIES = [
  ['mr', '最新'], ['mv', '最多观看'], ['mv_w', '周榜'], ['mv_m', '月榜'], ['tf', '最多爱心'],
  ['my:fav', '我的收藏'],
  ['c:doujin', '同人'], ['c:single', '单本'], ['c:short', '短篇'], ['c:hanman', '韩漫'], ['c:meiman', '美漫'], ['c:another', '其他']
].map(([id, name]) => ({ id, name, isRank: id === 'mv' || id === 'mv_w' || id === 'mv_m' || id === 'tf' }));

/** 公开 JM 算法（JMComic-Crawler-Python, MIT）：分段数 */
function segments(scrambleId, aid, filename) {
  if (aid < scrambleId) return 0;
  if (aid < 268850) return 10;
  const x = aid < 421926 ? 10 : 8;
  const h = host.crypto.md5(String(aid) + filename, { out: 'hex' });
  return (h.charCodeAt(h.length - 1) % x) * 2 + 2;
}

async function fetchDetail(id) {
  if (!/^\d+$/.test(String(id))) throw host.error('E_NOT_FOUND', '无效的本子 id');
  const { doc, res, base } = await getDoc('/album/' + id + '/');
  if (/\/error\//i.test(String(res.url || ''))) throw host.error('E_NOT_FOUND', '本子不存在：JM' + id);
  const h1 = doc.selectFirst('h1#book-name') || doc.selectFirst('h1');
  const img = doc.selectFirst('#album_photo_cover img');
  const epLinks = doc.select('.episode a[data-album]');
  if (!h1 && !img && !epLinks.length) throw host.error('E_NOT_FOUND', '本子不存在：JM' + id);
  let desc = '';
  for (const h of doc.select('h2.p-t-5')) { const t = clean(h.text()); if (t.startsWith('敘述') || t.startsWith('叙述')) { desc = t.replace(/^敘述：|^叙述：/, ''); break; } }
  const chapters = [], seen = {};
  for (const a of epLinks) {
    const pid = a.attr('data-album');
    if (!/^\d+$/.test(pid) || seen[pid]) continue;
    seen[pid] = 1;
    const h3 = a.selectFirst('h3');
    chapters.push({ id: pid, name: clean(h3 ? h3.text() : a.text()).replace(/\s.*$/, '') || ('第' + (chapters.length + 1) + '話'), idx: Number(a.attr('data-index') || chapters.length) });
  }
  chapters.sort((x, y) => x.idx - y.idx);
  const tags = [...new Set(doc.select('span[data-type="tags"] a').map(a => clean(a.text())).filter(Boolean))];
  const authors = [...new Set(doc.select('span[data-type="author"] a').map(a => clean(a.text())).filter(Boolean))];
  return {
    title: h1 ? clean(h1.text()) : id,
    cover: img ? abs(base, img.attr('data-original') || img.attr('src')) : '',
    desc,
    author: authors.join(' / '),
    tags,
    status: '',
    chapters: chapters.length ? chapters.map(c => ({ id: c.id, name: c.name })) : [{ id: String(id), name: '第1話' }]
  };
}

export default {
  async home() {
    const { doc, base } = await getDoc('/albums?o=mr&page=1');
    return { categories: CATEGORIES, items: parseCards(doc, base), hasMore: hasNext(doc, 1) };
  },

  async category({ id, page = 1 }) {
    if (id === 'my:fav') {
      const { doc, base } = await getDoc('/user/favorite/albums?page=' + page, { requireAuth: true });
      let items = parseCards(doc, base);
      if (!items.length) items = parseFavoriteFallback(doc, base);
      return { items, hasMore: items.length > 0 && hasNext(doc, page) };
    }
    let path;
    if (id.startsWith('c:')) path = '/albums/' + id.slice(2) + '?o=mr&page=' + page;
    else if (id === 'mv_w') path = '/albums?o=mv&t=w&page=' + page;
    else if (id === 'mv_m') path = '/albums?o=mv&t=m&page=' + page;
    else path = '/albums?o=' + encodeURIComponent(id) + '&page=' + page;
    const { doc, base } = await getDoc(path);
    const items = parseCards(doc, base);
    return { items, hasMore: items.length > 0 && hasNext(doc, page) };
  },

  async search({ keyword, page = 1 }) {
    const kw = String(keyword || '').trim();
    const jm = page === 1 && kw.match(/^(?:jm)?\s*(\d{4,8})$/i);
    if (jm) {
      const aid = jm[1];
      try {
        const d = await fetchDetail(aid);
        return {
          items: [{
            id: aid,
            title: d.title || ('JM' + aid),
            cover: d.cover || '',
            author: d.author || '',
            tags: d.tags || [],
            remarks: 'JM' + aid
          }],
          hasMore: false
        };
      } catch (e) {
        if (e.code !== 'E_NOT_FOUND') throw e;
      }
    }
    const { doc, base } = await getDoc('/search/photos?search_query=' + encodeURIComponent(kw) + '&page=' + page);
    const items = parseCards(doc, base);
    return { items, hasMore: items.length > 0 && hasNext(doc, page) };
  },

  async detail({ id }) {
    return fetchDetail(id);
  },

  async pages({ chapterId }) {
    if (!/^\d+$/.test(String(chapterId))) throw host.error('E_NOT_FOUND', '无效的章节 id');
    const { doc, body, base } = await getDoc('/photo/' + chapterId + '/');
    const sm = body.match(/var\s+scramble_id\s*=\s*(\d+)/);
    const am = body.match(/var\s+aid\s*=\s*(\d+)/);
    const scrambleId = sm ? Number(sm[1]) : SCRAMBLE_DEFAULT;
    const aid = am ? Number(am[1]) : Number(chapterId);
    const seen = {};
    const urls = doc.select('img[data-original*="/media/photos/"]').map(i => abs(base, i.attr('data-original')))
      .filter(u => /^https:\/\//.test(u) && !seen[u] && (seen[u] = 1));
    if (!urls.length) {
      if (/登入後觀看|登录后观看|請登入|请登录|會員專屬|会员专属/.test(body)) {
        throw host.error('E_LOGIN_REQUIRED', base + '/login');
      }
      throw host.error('E_PARSE', '章节里没有找到图片（可能需要登录或镜像异常）');
    }
    return {
      headers: { Referer: base + '/' },
      images: urls.map(url => {
        const file = (url.split('?')[0].split('/').pop() || '');
        const name = file.replace(/\.[^.]+$/, '');
        if (/\.gif$/i.test(file)) return { url };
        const n = segments(scrambleId, aid, name);
        return n > 1 ? { url, transform: { type: 'stripes', segments: n } } : { url };
      })
    };
  }
};
