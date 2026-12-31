// CraneRoute bridge: intercept https://cr-switch.loon/ requests,
// switch Loon policy groups by route label / profile, reply receipt.
// Label from X-CR-Route header or ?route= query; nonce from
// X-CR-Nonce header or ?nonce= query. Request never leaves device.
//
// 策略代号表（代号 -> Loon 策略组，组名 = CR + 已有订阅规则名）：
//   ai      -> CR-AI-meta-ai    twitter -> CR-Twitter
//   appstore-> CR-AppStore      openai  -> CR-OpenAI
//   tiktok  -> CR-TikTok        google  -> CR-Google
//   telegram-> CR-Telegram      github  -> CR-GitHub
//   netflix -> CR-Netflix       youtube -> CR-Youtube
//   disney  -> CR-Disney        facebook-> CR-Facebook
//   instagram-> CR-Instagram    spotify -> CR-Spotify
//   onedrive-> CR-OneDrive      out     -> CR-OUT（全局兜底）
// 对应订阅规则的 policy 已指向各自 CR 组，切换组即切换该规则线路。
//
// 地区字母：a=日本策略 b=美国策略 c=香港策略 d=台湾策略
//           e=韩国策略 f=新国策略 g=全球手动 h=DIRECT
//
// 绑定值格式（容器绑定时填）：
//   a..h          只切 CR-OUT（兼容旧绑定）
//   <代号>-<字母> 切 CR-<规则名> 组 + CR-OUT 到该地区，如 google-a、openai-b
//   profiles 里的配置档 ID：多组联动，见下方 profiles，可自行增删。
//
// 选项查询：GET https://cr-switch.loon/?list=1 返回 JSON 选项列表
// {ok:true, options:[{id,label}...], codes, profiles, regions}。
// 插件设置页/新增容器滚轮打开时拉取，改本脚本即更新插件选项；
// 拉不到时插件用内置默认列表兜底。
//
// 当前默认查询：GET https://cr-switch.loon/?current=1&nonce=<nonce>
// 返回 {ok, nonce, current, selected, error}：selected 是 CR-OUT 当前
// 选中名，current 是它映射回的地区字母 a..h。未绑定容器启动时插件先
// 查这个，把 current 写入该容器绑定（跟随当前默认状态），再走正常
// 切换确认。CR-OUT 选中名不在 a..h 表内时 ok=false、current=''。
(function () {
  var single = {
    a: '日本策略', b: '美国策略', c: '香港策略', d: '台湾策略',
    e: '韩国策略', f: '新国策略', g: '全球手动', h: 'DIRECT'
  };
  var codes = {
    ai: 'CR-AI-meta-ai', twitter: 'CR-Twitter', appstore: 'CR-AppStore',
    openai: 'CR-OpenAI', tiktok: 'CR-TikTok', google: 'CR-Google',
    telegram: 'CR-Telegram', github: 'CR-GitHub', netflix: 'CR-Netflix',
    youtube: 'CR-Youtube', disney: 'CR-Disney', facebook: 'CR-Facebook',
    instagram: 'CR-Instagram', spotify: 'CR-Spotify', onedrive: 'CR-OneDrive',
    out: 'CR-OUT'
  };
  // 多组联动配置档示例：一个容器同时定多条规则线路，按需改。
  var profiles = {
    ai_us: { 'CR-AI-meta-ai': '美国策略', 'CR-OpenAI': '美国策略', 'CR-Google': '美国策略', 'CR-OUT': '美国策略' },
    ai_jp: { 'CR-AI-meta-ai': '日本策略', 'CR-OpenAI': '日本策略', 'CR-Google': '日本策略', 'CR-OUT': '日本策略' },
    media_sg: { 'CR-Netflix': '新国策略', 'CR-Youtube': '新国策略', 'CR-Disney': '新国策略', 'CR-OUT': '新国策略' },
    social_sg: { 'CR-Twitter': '新国策略', 'CR-Telegram': '新国策略', 'CR-Facebook': '新国策略', 'CR-Instagram': '日本策略', 'CR-OUT': '新国策略' }
  };
  function reply(ok, nonce, selected, error) {
    var body = JSON.stringify({ ok: ok, nonce: nonce || '', selected: selected || '', error: error || '' });
    $done({ response: { status: ok ? 200 : 400, headers: { 'Content-Type': 'application/json' }, body: body } });
  }
  try {
    var url = ($request && $request.url) || '';
    var headers = ($request && $request.headers) || {};
    function header(name) {
      for (var k in headers) if (k.toLowerCase() === name) return headers[k];
      return '';
    }
    function query(name) {
      var m = url.match(new RegExp('[?&]' + name + '=([^&]*)'));
      return m ? decodeURIComponent(m[1]) : '';
    }
    var label = header('x-cr-route') || query('route');
    var nonce = header('x-cr-nonce') || query('nonce');
    if (query('list')) {
      // Hierarchical picker data: type -> code/profile -> region.
      var regions = [], codeList = [], profileList = [];
      for (var s in single) regions.push({ id: s, label: s + ' · ' + single[s] });
      for (var c in codes) codeList.push({ id: c, label: c + ' · ' + codes[c], group: codes[c] });
      for (var p in profiles) {
        var parts = [];
        for (var g in profiles[p]) parts.push(g + '=' + profiles[p][g]);
        profileList.push({ id: p, label: p + ' · ' + parts.join(' ') });
      }
      var body = JSON.stringify({ ok: true,
        types: ['不绑定', '全局地区', '按规则', '配置档'],
        regions: regions, codes: codeList, profiles: profileList });
      return $done({ response: { status: 200,
        headers: { 'Content-Type': 'application/json' }, body: body } });
    }
    if (query('current')) {
      var selected = '', current = '';
      if (typeof $config !== 'undefined' && typeof $config.getSelectedPolicy === 'function')
        selected = $config.getSelectedPolicy('CR-OUT') || '';
      for (var s2 in single) if (single[s2] === selected) current = s2;
      var cbody = JSON.stringify({ ok: !!current, nonce: nonce || '',
        current: current, selected: selected,
        error: current ? '' : (selected ? 'unknown current: ' + selected : 'no policy api') });
      return $done({ response: { status: current ? 200 : 400,
        headers: { 'Content-Type': 'application/json' }, body: cbody } });
    }
    var plan = profiles[label];
    if (!plan && single[label]) { plan = {}; plan['CR-OUT'] = single[label]; }
    if (!plan) {
      var m = label.match(/^([a-z]+)-([a-h])$/);
      if (m && codes[m[1]]) {
        plan = {};
        plan[codes[m[1]]] = single[m[2]];
        plan['CR-OUT'] = single[m[2]];
      }
    }
    if (!plan) return reply(false, nonce, '', 'unknown label');
    if (typeof $config === 'undefined' || typeof $config.setSelectPolicy !== 'function' ||
        typeof $config.getSelectedPolicy !== 'function') return reply(false, nonce, '', 'no policy api');
    var done = [];
    for (var group in plan) {
      var want = plan[group];
      var old = $config.getSelectedPolicy(group);
      if (old !== want) {
        if ($config.setSelectPolicy(group, want) !== true || $config.getSelectedPolicy(group) !== want) {
          for (var i = done.length - 1; i >= 0; i--) $config.setSelectPolicy(done[i][0], done[i][1]);
          return reply(false, nonce, $config.getSelectedPolicy('CR-OUT'), 'switch failed: ' + group);
        }
        done.push([group, old]);
      }
    }
    reply(true, nonce, $config.getSelectedPolicy('CR-OUT'), '');
  } catch (e) {
    reply(false, '', '', 'exception');
  }
}());
