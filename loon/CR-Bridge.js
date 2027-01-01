// CraneRoute bridge 0.6.3: intercept https://cr-switch.loon/ requests,
// switch Loon policy groups by route label / profile, reply receipt.
// Label from X-CR-Route header or ?route= query; nonce from
// X-CR-Nonce header or ?nonce= query. Request never leaves device.
//
// 0.6.3 动态组员发现：地区字母不再硬编码组名。每次切换先用
// $config.getSubPolicies(组) 读该 CR 组真实成员，按地区关键词匹配
// （a=日本 b=美国 c=香港 d=台湾 e=韩国 f=新国/新加坡 g=全球 h=DIRECT），
// 所以把组员「日本策略」换成「日本故障转移」后 a 自动切到新组员；
// 各组可不一致（CR-AI 用日本故障转移、CR-OUT 仍用日本策略也行）。
// 匹配不到明确报错（组名+地区），插件弹窗 fail-closed，不无声卡死。
//
// 代号表（代号 -> CR 组）：ai/twitter/appstore/openai/tiktok/google/
// telegram/github/netflix/youtube/disney/facebook/instagram/spotify/
// onedrive/out(CR-OUT)。绑定格式 a..h、<代号>-<字母>、配置档 ID。
// ?list=1 选项（地区名按 CR-OUT 真实成员动态生成）；?defaults=1 各组
// 默认恢复；?set-default-group=&value=<字母>；?defaults-table=1；
// ?restore=<JSON>&region=1；?current=1；?plan=<label>。
(function () {
  var regions = {
    a: { keys: ['日本'], fallback: '日本策略' },
    b: { keys: ['美国'], fallback: '美国策略' },
    c: { keys: ['香港'], fallback: '香港策略' },
    d: { keys: ['台湾'], fallback: '台湾策略' },
    e: { keys: ['韩国'], fallback: '韩国策略' },
    f: { keys: ['新国', '新加坡'], fallback: '新国策略' },
    g: { keys: ['全球'], fallback: '全球手动' },
    h: { keys: ['DIRECT'], fallback: 'DIRECT' }
  };
  var codes = {
    ai: 'CR-AI-meta-ai', twitter: 'CR-Twitter', appstore: 'CR-AppStore',
    openai: 'CR-OpenAI', tiktok: 'CR-TikTok', google: 'CR-Google',
    telegram: 'CR-Telegram', github: 'CR-GitHub', netflix: 'CR-Netflix',
    youtube: 'CR-Youtube', disney: 'CR-Disney', facebook: 'CR-Facebook',
    instagram: 'CR-Instagram', spotify: 'CR-Spotify', onedrive: 'CR-OneDrive',
    out: 'CR-OUT'
  };
  // 配置档：值是地区字母，逐组动态解析。
  var profiles = {
    ai_us: { 'CR-AI-meta-ai': 'b', 'CR-OpenAI': 'b', 'CR-Google': 'b', 'CR-OUT': 'b' },
    ai_jp: { 'CR-AI-meta-ai': 'a', 'CR-OpenAI': 'a', 'CR-Google': 'a', 'CR-OUT': 'a' },
    media_sg: { 'CR-Netflix': 'f', 'CR-Youtube': 'f', 'CR-Disney': 'f', 'CR-OUT': 'f' },
    social_sg: { 'CR-Twitter': 'f', 'CR-Telegram': 'f', 'CR-Facebook': 'f', 'CR-Instagram': 'a', 'CR-OUT': 'f' }
  };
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
  function reply(ok, selected, error, extra) {
    var body = { ok: ok, nonce: nonce || '', selected: selected || '', error: error || '' };
    if (extra) for (var k in extra) body[k] = extra[k];
    $done({ response: { status: ok ? 200 : 400,
      headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) } });
  }
  function hasApi() {
    return typeof $config !== 'undefined' &&
      typeof $config.getSelectedPolicy === 'function' &&
      typeof $config.setSelectPolicy === 'function';
  }
  function letterOfName(name) {
    if (!name) return '';
    for (var l in regions) {
      if (name === regions[l].fallback) return l;
      for (var i = 0; i < regions[l].keys.length; i++)
        if (name.indexOf(regions[l].keys[i]) >= 0) return l;
    }
    return '';
  }
  // Fetch real members for each group; cb({group:[names]}). Falls back to
  // empty lists when getSubPolicies is unavailable (old Loon), in which
  // case resolution uses the fallback names as before.
  function fetchMembers(groups, cb) {
    var out = {}, idx = 0;
    function next() {
      if (idx >= groups.length) return cb(out);
      var g = groups[idx++];
      if (typeof $config === 'undefined' || typeof $config.getSubPolicies !== 'function') {
        out[g] = []; return next();
      }
      var called = false;
      try {
        $config.getSubPolicies(g, function (text) {
          if (called) return; called = true;
          var arr = [];
          try { arr = typeof text === 'string' ? JSON.parse(text) : text; } catch (e) { arr = []; }
          if (!arr || typeof arr.length !== 'number') arr = [];
          var names = [];
          for (var i = 0; i < arr.length; i++) {
            var it = arr[i];
            names.push(typeof it === 'string' ? it : (it && (it.name || it.policy || it.title)) || '');
          }
          out[g] = names.filter(function (n) { return !!n; });
          next();
        });
      } catch (e) { out[g] = []; next(); }
    }
    next();
  }
  // Resolve one wanted value (letter or explicit name) inside a group.
  function resolve(members, want) {
    var letter = regions[want] ? want : letterOfName(want);
    if (!members || !members.length)
      return regions[want] ? regions[want].fallback : want;
    if (members.indexOf(want) >= 0) return want;
    if (letter && members.indexOf(regions[letter].fallback) >= 0)
      return regions[letter].fallback;
    if (letter) {
      for (var i = 0; i < members.length; i++)
        if (letterOfName(members[i]) === letter) return members[i];
    }
    return null;
  }
  // Switch {group: letterOrName}; cb(ok, error, preGroups).
  function switchPlan(plan, cb) {
    var groups = Object.keys(plan);
    fetchMembers(groups, function (members) {
      var want = {}, pre = {};
      for (var i = 0; i < groups.length; i++) {
        var g = groups[i];
        pre[g] = $config.getSelectedPolicy(g) || '';
        var r = resolve(members[g], plan[g]);
        if (!r) return cb(false, g + ' 里没有「' +
          (regions[plan[g]] ? regions[plan[g]].keys[0] : plan[g]) +
          '」地区组员（现有：' + (members[g].join('/') || '无') + '），请在 Loon 里给该组加回对应地区组员或改绑定', pre);
        want[g] = r;
      }
      var done = [];
      for (var j = 0; j < groups.length; j++) {
        var gg = groups[j];
        if (pre[gg] !== want[gg]) {
          if ($config.setSelectPolicy(gg, want[gg]) !== true ||
              $config.getSelectedPolicy(gg) !== want[gg]) {
            for (var k = done.length - 1; k >= 0; k--)
              $config.setSelectPolicy(done[k][0], done[k][1]);
            return cb(false, 'switch failed: ' + gg + ' -> ' + want[gg], pre);
          }
          done.push([gg, pre[gg]]);
        }
      }
      cb(true, '', pre);
    });
  }
  function planFor(lbl) {
    if (profiles[lbl]) return profiles[lbl];
    if (regions[lbl]) { var p = {}; p['CR-OUT'] = lbl; return p; }
    var m = lbl.match(/^([a-z]+)-([a-h])$/);
    if (m && codes[m[1]]) {
      var p2 = {}; p2[codes[m[1]]] = m[2]; p2['CR-OUT'] = m[2]; return p2;
    }
    return null;
  }
  function defaultsStore(read, value) {
    try {
      if (typeof $persistentStore === 'undefined') return null;
      if (read) { var raw = $persistentStore.read('cr_group_defaults'); return raw ? JSON.parse(raw) : null; }
      $persistentStore.write(JSON.stringify(value), 'cr_group_defaults'); return value;
    } catch (e) { return null; }
  }
  try {
    if (query('list')) {
      return fetchMembers(['CR-OUT'], function (members) {
        var regionList = [], codeList = [], profileList = [];
        for (var s in regions) {
          var r = resolve(members['CR-OUT'], s);
          regionList.push({ id: s, label: s + ' · ' + (r || regions[s].fallback + '（CR-OUT 无此组员）') });
        }
        for (var c in codes) codeList.push({ id: c, label: c + ' · ' + codes[c], group: codes[c] });
        for (var p in profiles) {
          var parts = [];
          for (var g in profiles[p]) parts.push(g + '=' + regions[profiles[p][g]].fallback);
          profileList.push({ id: p, label: p + ' · ' + parts.join(' ') });
        }
        $done({ response: { status: 200, headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ ok: true, types: ['不绑定', '全局地区', '按规则', '配置档'],
            regions: regionList, codes: codeList, profiles: profileList }) } });
      });
    }
    if (!hasApi()) return reply(false, '', 'no policy api');
    if (query('current')) {
      var selected = $config.getSelectedPolicy('CR-OUT') || '';
      var current = letterOfName(selected);
      return reply(!!current, selected,
        current ? '' : 'unknown current: ' + selected, { current: current });
    }
    var allGroups = [];
    for (var dc in codes) if (allGroups.indexOf(codes[dc]) < 0) allGroups.push(codes[dc]);
    if (query('defaults') || query('set-defaults') || query('defaults-table') || query('set-default-group')) {
      var defaults = query('set-defaults') ? null : defaultsStore(true);
      if (!defaults) {
        defaults = {};
        for (var i3 = 0; i3 < allGroups.length; i3++)
          defaults[allGroups[i3]] = $config.getSelectedPolicy(allGroups[i3]) || '';
        defaultsStore(false, defaults);
      }
      if (query('set-default-group')) {
        var sg = query('set-default-group'), sv = query('value');
        if (allGroups.indexOf(sg) < 0 || !regions[sv])
          return reply(false, '', 'bad group/value');
        return fetchMembers([sg], function (members) {
          var r = resolve(members[sg], sv);
          if (!r) return reply(false, '', sg + ' 里没有「' + regions[sv].keys[0] + '」地区组员，默认未保存');
          defaults[sg] = r; defaultsStore(false, defaults);
          reply(true, $config.getSelectedPolicy('CR-OUT'), '', { groups: defaults });
        });
      }
      if (query('defaults-table'))
        return reply(true, $config.getSelectedPolicy('CR-OUT'), '', { groups: defaults });
      var onlyGroups = query('groups') ? query('groups').split(',') : null;
      var plan = {};
      for (var dg in defaults) {
        if (allGroups.indexOf(dg) < 0) continue;
        if (onlyGroups && onlyGroups.indexOf(dg) < 0) continue;
        if (!defaults[dg]) return reply(false, '', dg + ' 默认状态为空，请在插件设置里重选该组默认');
        plan[dg] = defaults[dg];
      }
      return switchPlan(plan, function (ok, err) {
        reply(ok, $config.getSelectedPolicy('CR-OUT'), err, { groups: defaults });
      });
    }
    if (query('plan')) {
      var pplan = planFor(query('plan'));
      if (!pplan) return reply(false, '', 'unknown label');
      var groups = {};
      for (var pg in pplan) groups[pg] = $config.getSelectedPolicy(pg) || '';
      return reply(true, $config.getSelectedPolicy('CR-OUT'), '', { groups: groups });
    }
    if (query('restore')) {
      var rplan;
      try { rplan = JSON.parse(query('restore')); } catch (e) { return reply(false, '', 'bad restore'); }
      if (!rplan || typeof rplan !== 'object') return reply(false, '', 'bad restore');
      var validGroups = {};
      for (var vc in codes) validGroups[codes[vc]] = true;
      for (var rg in rplan)
        if (!validGroups[rg]) return reply(false, '', 'unknown group: ' + rg);
      return switchPlan(rplan, function (ok, err) {
        reply(ok, $config.getSelectedPolicy('CR-OUT'), err);
      });
    }
    var plan2 = planFor(label);
    if (!plan2) return reply(false, '', 'unknown label: ' + label);
    return switchPlan(plan2, function (ok, err, pre) {
      reply(ok, $config.getSelectedPolicy('CR-OUT'), err, { groups: pre });
    });
  } catch (e) {
    reply(false, '', 'exception: ' + (e && e.message ? e.message : e));
  }
}());
