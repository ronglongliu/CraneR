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
// 退出回退快照：GET ?plan=<label>&nonce= 返回该 label 将切换的每个组
// 当前选中 {ok,nonce,groups:{组名:选中名}}，即各规则组自己的默认状态。
// 退出恢复：GET ?restore=<urlencode JSON {组名:选中名或地区字母}>&region=1
// region=1 时值是地区字母 a..h；否则值是选中名。逐组恢复，失败回滚。
//
// 各组默认表：?defaults=1 把每个 CR-* 组恢复到它自己对应的默认状态
// （默认表存 Loon persistentStore，首次调用以当前各组选中为默认记录；
// ?set-defaults=1 重新记录当前各组选中为默认）。未绑定容器启动走这个，
// 不再跟随 CR-OUT 当前选中统一绑定。
// 当前默认查询 ?current=1 保留兼容旧版插件。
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


    function defaultsStore(read, value) {
      try {
        if (typeof $persistentStore === 'undefined') return null;
        if (read) { var raw = $persistentStore.read('cr_group_defaults'); return raw ? JSON.parse(raw) : null; }
        $persistentStore.write(JSON.stringify(value), 'cr_group_defaults'); return value;
      } catch (e) { return null; }
    }
    if (query('defaults') || query('set-defaults') || query('defaults-table') || query('set-default-group')) {
      if (typeof $config === 'undefined' || typeof $config.getSelectedPolicy !== 'function' ||
          typeof $config.setSelectPolicy !== 'function') return reply(false, nonce, '', 'no policy api');
      var allGroups = [];
      for (var dc in codes) if (allGroups.indexOf(codes[dc]) < 0) allGroups.push(codes[dc]);
      var defaults = query('set-defaults') ? null : defaultsStore(true);
      if (query('set-default-group')) {
        var sg = query('set-default-group'), sv = single[query('value')];
        if (allGroups.indexOf(sg) < 0 || !sv) return reply(false, nonce, '', 'bad group/value');
        if (!defaults) { defaults = {}; for (var i4 = 0; i4 < allGroups.length; i4++) defaults[allGroups[i4]] = $config.getSelectedPolicy(allGroups[i4]) || ''; }
        defaults[sg] = sv; defaultsStore(false, defaults);
        var sbody = JSON.stringify({ ok: true, nonce: nonce || '', groups: defaults, selected: $config.getSelectedPolicy('CR-OUT') || '', error: '' });
        return $done({ response: { status: 200, headers: { 'Content-Type': 'application/json' }, body: sbody } });
      }
      if (!defaults) {
        defaults = {};
        for (var i3 = 0; i3 < allGroups.length; i3++) defaults[allGroups[i3]] = $config.getSelectedPolicy(allGroups[i3]) || '';
        defaultsStore(false, defaults);
      }
      if (query('defaults-table')) {
        var tbody = JSON.stringify({ ok: true, nonce: nonce || '', groups: defaults, selected: $config.getSelectedPolicy('CR-OUT') || '', error: '' });
        return $done({ response: { status: 200, headers: { 'Content-Type': 'application/json' }, body: tbody } });
      }
      var onlyGroups = query('groups') ? query('groups').split(',') : null;
      var validNames2 = {};
      for (var vs2 in single) validNames2[single[vs2]] = true;
      var done3 = [];
      for (var dg in defaults) {
        if (allGroups.indexOf(dg) < 0 || !validNames2[defaults[dg]]) continue;
        if (onlyGroups && onlyGroups.indexOf(dg) < 0) continue;
        var old3 = $config.getSelectedPolicy(dg);
        if (old3 !== defaults[dg]) {
          if ($config.setSelectPolicy(dg, defaults[dg]) !== true || $config.getSelectedPolicy(dg) !== defaults[dg]) {
            for (var j3 = done3.length - 1; j3 >= 0; j3--) $config.setSelectPolicy(done3[j3][0], done3[j3][1]);
            return reply(false, nonce, $config.getSelectedPolicy('CR-OUT'), 'defaults restore failed: ' + dg);
          }
          done3.push([dg, old3]);
        }
      }
      var dbody = JSON.stringify({ ok: true, nonce: nonce || '', groups: defaults,
        selected: $config.getSelectedPolicy('CR-OUT') || '', error: '' });
      return $done({ response: { status: 200, headers: { 'Content-Type': 'application/json' }, body: dbody } });
    }
    function planFor(lbl) {
      var pl = profiles[lbl];
      if (!pl && single[lbl]) { pl = {}; pl['CR-OUT'] = single[lbl]; }
      if (!pl) {
        var mm = lbl.match(/^([a-z]+)-([a-h])$/);
        if (mm && codes[mm[1]]) { pl = {}; pl[codes[mm[1]]] = single[mm[2]]; pl['CR-OUT'] = single[mm[2]]; }
      }
      return pl;
    }
    if (query('plan')) {
      var pplan = planFor(query('plan'));
      if (!pplan) return reply(false, nonce, '', 'unknown label');
      if (typeof $config === 'undefined' || typeof $config.getSelectedPolicy !== 'function')
        return reply(false, nonce, '', 'no policy api');
      var groups = {};
      for (var pg in pplan) groups[pg] = $config.getSelectedPolicy(pg) || '';
      var pbody = JSON.stringify({ ok: true, nonce: nonce || '', groups: groups,
        selected: $config.getSelectedPolicy('CR-OUT') || '', error: '' });
      return $done({ response: { status: 200, headers: { 'Content-Type': 'application/json' }, body: pbody } });
    }
    if (query('restore')) {
      var rplan;
      try { rplan = JSON.parse(query('restore')); } catch (e) { return reply(false, nonce, '', 'bad restore'); }
      if (!rplan || typeof rplan !== 'object') return reply(false, nonce, '', 'bad restore');
      var validGroups = {}, validNames = {};
      for (var vc in codes) validGroups[codes[vc]] = true;
      for (var vs in single) validNames[single[vs]] = true;
      var want2 = {};
      for (var rg in rplan) {
        if (!validGroups[rg]) return reply(false, nonce, '', 'unknown group: ' + rg);
        var rv = query('region') ? single[rplan[rg]] : rplan[rg];
        if (!rv || !validNames[rv]) return reply(false, nonce, '', 'unknown selection: ' + rplan[rg]);
        want2[rg] = rv;
      }
      if (typeof $config === 'undefined' || typeof $config.setSelectPolicy !== 'function' ||
          typeof $config.getSelectedPolicy !== 'function') return reply(false, nonce, '', 'no policy api');
      var done2 = [];
      for (var wg in want2) {
        var old2 = $config.getSelectedPolicy(wg);
        if (old2 !== want2[wg]) {
          if ($config.setSelectPolicy(wg, want2[wg]) !== true || $config.getSelectedPolicy(wg) !== want2[wg]) {
            for (var j = done2.length - 1; j >= 0; j--) $config.setSelectPolicy(done2[j][0], done2[j][1]);
            return reply(false, nonce, $config.getSelectedPolicy('CR-OUT'), 'restore failed: ' + wg);
          }
          done2.push([wg, old2]);
        }
      }
      return reply(true, nonce, $config.getSelectedPolicy('CR-OUT'), '');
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
    var done = [], preGroups = {};
    for (var pg2 in plan) preGroups[pg2] = $config.getSelectedPolicy(pg2) || '';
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
    // 0.6.2: receipt carries pre-switch snapshot, plugin needs no ?plan trip.
    var rbody = JSON.stringify({ ok: true, nonce: nonce || '', groups: preGroups,
      selected: $config.getSelectedPolicy('CR-OUT') || '', error: '' });
    $done({ response: { status: 200, headers: { 'Content-Type': 'application/json' }, body: rbody } });
  } catch (e) {
    reply(false, '', '', 'exception');
  }
}());
