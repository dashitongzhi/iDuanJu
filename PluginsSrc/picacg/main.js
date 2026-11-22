// 哔咔漫画（PicACG）· i短剧 idj1 漫画插件
const MIRRORS = ['picaapi.picacomic.com', 'api.go2778.com', 'bika-api.xyz'];
const API_KEY = 'C69BAF41DA5ABD1FFEDC6D2FEA56B';
const HMAC_SECRET = '~d}$Q7$eIni=V)9\\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn';

function selectedMirror() {
  const m = String(host.settings.mirror || '').trim();
  return m && m !== '自动' ? m : '';
}

function candidates() {
  const fixed = selectedMirror();
  if (fixed) return [fixed];
  const last = host.storage.get('mirror');
  return (last ? [last] : []).concat(MIRRORS.filter(d => d !== last));
}

function quality() {
  return String(host.settings.quality || 'original').trim() || 'original';
}

function signHeaders(path, method, token) {
  const ts = String(Math.floor(Date.now() / 1000));
  const nonce = host.crypto.randomHex(16);
  const cleanPath = String(path).replace(/^\//, '');
  const raw = (cleanPath + ts + nonce + method.toUpperCase() + API_KEY).toLowerCase();
  const signature = host.crypto.hmac('sha256', HMAC_SECRET, raw, { out: 'hex' });
  const h = {
    'api-key': API_KEY,
    accept: 'application/vnd.picacomic.com.v1+json',
    'app-channel': '2',
    'app-version': '2.2.1.2.3.3',
    'app-uuid': 'defaultUuid',
    'app-platform': 'android',
    'app-build-version': '44',
    'image-quality': quality(),
    nonce,
    time: ts,
    signature,
    'User-Agent': 'okhttp/3.8.1'
  };
  if (token) h.authorization = token;
  return h;
}

function credentials() {
  const email = String(host.settings.email || '').trim();
  const password = String(host.settings.password || '');
  return { email, password, ok: Boolean(email && password) };
}

async function rawRequest(base, path, method, body, token) {
  const cleanPath = String(path).replace(/^\//, '');
  const opt = {
    url: base + '/' + cleanPath,
    method,
    headers: signHeaders(cleanPath, method, token),
    responseType: 'text',
    timeout: 15000
  };
  if (body !== undefined) {
    opt.bodyType = 'json';
    opt.body = body;
  }
  const res = await host.http.request(opt);
  let json = null;
  try { json = JSON.parse(res.body); } catch (_) {}
  return { res, json };
}

async function signIn() {
  const { email, password, ok } = credentials();
  if (!ok) throw host.error('E_LOGIN_REQUIRED', '请在「账号设置」填写哔咔账号（邮箱）和密码');
  let lastErr = null;
  for (const d of candidates()) {
    const base = 'https://' + d;
    try {
      const { res, json } = await rawRequest(base, 'auth/sign-in', 'POST', { email, password }, '');
      if (json && Number(json.code) === 200 && json.data && json.data.token) {
        host.storage.set('token', json.data.token);
        host.storage.set('tokenEmail', email);
        if (!selectedMirror()) host.storage.set('mirror', d);
        host.log('哔咔登录成功');
        return json.data.token;
      }
      if (res.status === 400 || res.status === 401 || (json && [400, 401, 1004].includes(Number(json.code)))) {
        throw host.error('E_LOGIN_REQUIRED', '哔咔账号或密码错误：' + ((json && json.message) || res.status));
      }
      lastErr = host.error('E_HTTP', d + ' 登录返回 HTTP ' + res.status);
    } catch (e) {
      if (e.code === 'E_LOGIN_REQUIRED') throw e;
      lastErr = e;
    }
  }
  throw lastErr || host.error('E_NETWORK', '哔咔分流均不可用');
}

async function getToken() {
  const { email, ok } = credentials();
  const saved = host.storage.get('token');
  const savedEmail = host.storage.get('tokenEmail');
  if (saved && (!ok || savedEmail === email)) return saved;
  return signIn();
}

async function api(path, opts = {}) {
  const method = (opts.method || 'GET').toUpperCase();
  let token = await getToken();
  let lastErr = null;
  for (const d of candidates()) {
    const base = 'https://' + d;
    try {
      let { res, json } = await rawRequest(base, path, method, opts.body, token);
      if (res.status === 401 || (json && Number(json.code) === 401)) {
        host.storage.remove('token');
        token = await signIn();
        ({ res, json } = await rawRequest(base, path, method, opts.body, token));
      }
      if (res.status === 401 || (json && Number(json.code) === 401)) {
        throw host.error('E_LOGIN_REQUIRED', '登录已失效，请检查哔咔账号密码');
      }
      if (res.status === 404 || (json && Number(json.code) === 404)) {
        throw host.error('E_NOT_FOUND', '内容不存在');
      }
      if (json && Number(json.code) === 200) {
        if (!selectedMirror()) host.storage.set('mirror', d);
        return json.data || {};
      }
      lastErr = host.error('E_HTTP', (json && json.message) || (d + ' HTTP ' + res.status));
    } catch (e) {
      if (e.code === 'E_LOGIN_REQUIRED' || e.code === 'E_NOT_FOUND') throw e;
      lastErr = e;
      host.log(d + ' 请求失败：' + e.message);
    }
  }
  throw lastErr || host.error('E_HTTP', '所有哔咔分流都不可用');
}

function imgURL(thumb) {
  if (!thumb || !thumb.path) return '';
  const server = String(thumb.fileServer || '').replace(/^http:\/\//, 'https://').replace(/\/+$/, '');
  const p = String(thumb.path).replace(/^\/+/, '');
  if (!server) return '';
  if (/^https?:\/\//i.test(p)) return p.replace(/^http:\/\//, 'https://');
  if (server.endsWith('/static') || p.startsWith('static/')) return server + '/' + p;
  return server + '/static/' + p;
}

function mapComic(c) {
  if (!c || !c._id) return null;
  const tags = Array.isArray(c.tags) ? c.tags : [];
  const cats = Array.isArray(c.categories) ? c.categories : [];
  return {
    id: String(c._id),
    title: String(c.title || ''),
    cover: imgURL(c.thumb),
    author: String(c.author || ''),
    tags: [...new Set(cats.concat(tags))].slice(0, 20),
    remarks: c.finished ? '已完结' : (c.pagesCount ? c.pagesCount + 'P' : '')
  };
}

function mapPage(data) {
  const docs = (data && data.comics && Array.isArray(data.comics.docs)) ? data.comics.docs : (Array.isArray(data && data.comics) ? data.comics : []);
  const page = Number((data && data.comics && data.comics.page) || 1);
  const pages = Number((data && data.comics && data.comics.pages) || 1);
  return {
    items: docs.map(mapComic).filter(i => i && i.title),
    hasMore: page < pages
  };
}

const CATEGORIES = [
  ['rank:H24', '24h热榜', true],
  ['rank:D7', '7日榜', true],
  ['rank:D30', '30日榜', true],
  ['my:fav', '我的收藏', false],
  ['cat:大家都在看', '大家都在看', false],
  ['cat:那年今天', '那年今天', false],
  ['cat:CG雜圖', 'CG杂图', false],
  ['cat:單行本', '单行本', false],
  ['cat:短篇', '短篇', false],
  ['cat:全彩', '全彩', false],
  ['cat:長篇', '长篇', false],
  ['cat:同人', '同人', false],
  ['cat:純愛', '纯爱', false],
  ['cat:韓漫', '韩漫', false]
].map(([id, name, isRank]) => ({ id, name, isRank }));

export default {
  async home() {
    const data = await api('comics/leaderboard?tt=H24&ct=VC');
    const items = (Array.isArray(data.comics) ? data.comics : []).map(mapComic).filter(i => i && i.title);
    return { categories: CATEGORIES, items, hasMore: false };
  },

  async category({ id, page = 1 }) {
    if (id.startsWith('rank:')) {
      if (page > 1) return { items: [], hasMore: false };
      const tt = id.slice(5);
      const data = await api('comics/leaderboard?tt=' + encodeURIComponent(tt) + '&ct=VC');
      const items = (Array.isArray(data.comics) ? data.comics : []).map(mapComic).filter(i => i && i.title);
      return { items, hasMore: false };
    }
    if (id === 'my:fav') {
      const data = await api('users/favourite?s=dd&page=' + page);
      return mapPage(data);
    }
    const c = id.startsWith('cat:') ? id.slice(4) : id;
    const data = await api('comics?page=' + page + '&c=' + encodeURIComponent(c) + '&s=dd');
    return mapPage(data);
  },

  async search({ keyword, page = 1 }) {
    const data = await api('comics/advanced-search?page=' + page, {
      method: 'POST',
      body: { keyword: String(keyword || '').trim(), sort: 'dd' }
    });
    return mapPage(data);
  },

  async detail({ id }) {
    const cid = encodeURIComponent(String(id));
    const data = await api('comics/' + cid);
    const c = data.comic || {};
    const eps = [];
    let p = 1, totalPages = 1;
    while (p <= totalPages && p <= 10) {
      const ed = await api('comics/' + cid + '/eps?page=' + p);
      const block = ed.eps || {};
      totalPages = Number(block.pages || 1);
      for (const ep of (block.docs || [])) {
        eps.push({ id: id + ':' + ep.order, name: String(ep.title || ('第' + ep.order + '话')), order: Number(ep.order || 0) });
      }
      p += 1;
    }
    eps.sort((a, b) => a.order - b.order);
    return {
      title: String(c.title || id),
      cover: imgURL(c.thumb),
      desc: String(c.description || ''),
      author: String(c.author || ''),
      tags: [...new Set((c.categories || []).concat(c.tags || []))],
      status: c.finished ? 'completed' : 'ongoing',
      chapters: eps.length ? eps.map(e => ({ id: e.id, name: e.name })) : [{ id: id + ':1', name: '第1话' }]
    };
  },

  async pages({ chapterId }) {
    const parts = String(chapterId).split(':');
    const cid = parts[0], order = parts[1] || '1';
    if (!cid) throw host.error('E_NOT_FOUND', '无效的章节 id');
    const urls = [];
    let p = 1, totalPages = 1;
    while (p <= totalPages && p <= 30) {
      const data = await api('comics/' + encodeURIComponent(cid) + '/order/' + encodeURIComponent(order) + '/pages?page=' + p);
      const block = data.pages || {};
      totalPages = Number(block.pages || 1);
      for (const doc of (block.docs || [])) {
        const u = imgURL(doc.media);
        if (u) urls.push(u);
      }
      p += 1;
    }
    if (!urls.length) throw host.error('E_PARSE', '章节里没有找到图片');
    return { images: urls.map(url => ({ url })) };
  }
};
