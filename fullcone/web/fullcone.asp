<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<meta http-equiv="X-UA-Compatible" content="IE=Edge" />
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<meta http-equiv="Pragma" content="no-cache" />
<meta http-equiv="Expires" content="-1" />
<title>FullCone NAT</title>
<link rel="stylesheet" type="text/css" href="/index_style.css" />
<link rel="stylesheet" type="text/css" href="/form_style.css" />
<script type="text/javascript" src="/js/jquery.js"></script>
<script type="text/javascript" src="/state.js"></script>
<script type="text/javascript" src="/general.js"></script>
<script type="text/javascript" src="/popup.js"></script>
<script type="text/javascript">
// fullcone-native-page:fullcone
var custom_settings = <% get_custom_settings(); %>;
var currentPage = window.location.pathname.replace(/^\//, "");

function setting(name, fallback) {
  var value = custom_settings[name];
  return value === undefined || value === "" ? fallback : String(value);
}
function setFlag(name, fallback) {
  document.getElementById(name).checked = setting(name, fallback) === "1";
}
function initial() {
  show_menu();
  setFlag("fullcone_enable", "0");
  setFlag("fullcone_random", "0");
  setFlag("fullcone_hairpin", "0");
  document.getElementById("fullcone_scope").value = setting("fullcone_scope", "clients");
  document.getElementById("fullcone_clients").value = setting("fullcone_clients", "");
  ["port_start", "port_end", "rand_method"].forEach(function(name) {
    var defaults = {port_start:"40000", port_end:"60000", rand_method:"2"};
    document.getElementById("fullcone_" + name).value = setting("fullcone_" + name, defaults[name]);
  });
  toggleScope(); toggleRandom(); refreshFullconeStatus(); refreshLog();
  window.setInterval(refreshFullconeStatus, 5000);
}
function collect() {
  ["enable", "random", "hairpin"].forEach(function(name) {
    custom_settings["fullcone_" + name] = document.getElementById("fullcone_" + name).checked ? "1" : "0";
  });
  ["scope", "clients", "port_start", "port_end", "rand_method"].forEach(function(name) {
    custom_settings["fullcone_" + name] = document.getElementById("fullcone_" + name).value.replace(/^\s+|\s+$/g, "");
  });
}
// httpd's write_custom_settings rewrites the whole custom_settings.txt from
// amng_custom, so only 保存并应用 may send it: a snapshot taken at page load
// would persist unapplied edits and roll back what the backend wrote since.
// Stop persists its own disable; the self-test changes no settings.
function submitAction(action, wait) {
  var custom = document.getElementById("amng_custom");
  var save = action === "restart_fullcone";
  if (save) {
    collect();
    custom.value = JSON.stringify(custom_settings);
  } else {
    custom.value = "";
  }
  custom.disabled = !save;
  document.getElementById("action_script").value = action;
  document.getElementById("action_wait").value = String(wait || 5);
  document.getElementById("current_page").value = currentPage;
  document.getElementById("next_page").value = currentPage;
  // Argless on purpose: start_apply.htm's response drives the one 0-100%
  // counter via parent.showLoading(restart_time, "waiting"); passing seconds
  // here would start a second timer chain on the shared y/progress globals.
  showLoading();
  document.getElementById("applyForm").submit();
}
function toggleScope() {
  document.getElementById("clientRow").style.display = document.getElementById("fullcone_scope").value === "clients" ? "" : "none";
}
function toggleRandom() {
  document.getElementById("randomRows").style.display = document.getElementById("fullcone_random").checked ? "" : "none";
}
// status.json is a snapshot the router refreshes once a minute and after
// every action; the page only reads it (an apply-based refresh would pause
// the firmware's WAN checks).  The sample time tells how old it is.
function refreshFullconeStatus() {
  $.getJSON("/ext/fullcone/status.json?_=" + Date.now()).done(function(s) {
    var runState = document.getElementById("runState");
    if (s.running) { runState.textContent = "运行中"; runState.className = "good"; }
    else if (s.enabled === "1") { runState.textContent = "未生效"; runState.className = "bad"; }
    else { runState.textContent = "已停用"; runState.className = ""; }
    var shownScope = s.running ? s.active_scope : s.scope;
    var shownClients = s.running ? s.active_clients : s.clients;
    document.getElementById("scopeState").textContent = shownScope === "all" ? "全部内网设备" : (shownClients || "—");
    document.getElementById("counterState").textContent = "出站 " + s.post_packets + " / 入站 " + s.pre_packets +
      (s.sampled ? " (" + s.sampled.split(" ").pop() + ")" : "");
    var diag = "WAN: " + (s.diag_wan || "—");
    if (s.diag_br0) diag += " / LAN: " + s.diag_br0;
    document.getElementById("diagState").textContent = diag;
    var errRow = document.getElementById("errorRow");
    if (s.last_error) {
      document.getElementById("errorState").textContent = s.last_error;
      errRow.style.display = "";
    } else {
      errRow.style.display = "none";
    }
    var p = String(s.firmware || "").split("/");
    var fw = p.length === 3 ? p[0].replace(/\./g, "").slice(0, 4) + "." + p[1] + "_" + p[2] : s.firmware;
    var modText = s.module ? "模块已加载" : "模块未加载";
    var accelText = (s.acceleration || "").replace(/^硬件加速：/, "加速：").replace(/（.*）/, "");
    document.getElementById("envState").textContent = s.version + " / " + s.model + " (" + fw + ") / " + modText + (accelText ? " / " + accelText : "");
  });
}
function refreshLog() {
  $.get("/ext/fullcone/log.htm?_=" + Date.now()).done(function(text) {
    document.getElementById("log").textContent = text || "暂无日志";
  });
}
</script>
<style type="text/css">
.good{color:#2ecc71;font-weight:bold}.bad{color:#ff6b6b;font-weight:bold}
.buttons{padding:10px 0;text-align:center}.buttons input{margin:0 4px}
#log{background:#111;color:#ddd;min-height:140px;max-height:260px;overflow:auto;white-space:pre-wrap;padding:10px;margin:0;font:12px monospace}
.hint{color:#FFCC00;margin-left:6px}
</style>
</head>
<body onload="initial();" class="bg">
<div id="TopBanner"></div>
<div id="Loading" class="popup_bg"></div>
<table class="content" align="center" cellpadding="0" cellspacing="0">
<tr>
<td width="17">&nbsp;</td>
<td valign="top" width="202">
<div id="mainMenu"></div>
<div id="subMenu"></div>
</td>
<td valign="top">
<div id="tabMenu" class="submenuBlock"></div>
<table width="98%" border="0" align="left" cellpadding="0" cellspacing="0">
<tr>
<td valign="top">
<table width="760px" border="0" cellpadding="4" cellspacing="0" bordercolor="#6b8fa3" class="FormTitle" id="FormTitle">
<tbody>
<tr bgcolor="#4D595D">
<td valign="top">
<div>&nbsp;</div>
<div class="formfonttitle">FullCone NAT</div>
<div style="margin:10px 0 10px 5px;" class="splitLine"></div>
<div class="formfontdesc">为内网设备开启 Full Cone NAT (NAT1)。</div>
<table width="100%" border="1" align="center" cellpadding="4" cellspacing="0" bordercolor="#6b8fa3" class="FormTable" style="margin-top:8px;">
<thead><tr><td colspan="2">状态</td></tr></thead>
<tr><th>运行状态</th><td id="runState">读取中…</td></tr>
<tr id="errorRow" style="display:none"><th>错误信息</th><td id="errorState" class="bad"></td></tr>
<tr><th>生效范围</th><td id="scopeState">读取中…</td></tr>
<tr><th>报文计数</th><td id="counterState">读取中…</td></tr>
<tr><th>STUN 自检</th><td id="diagState">—</td></tr>
<tr><th>运行环境</th><td id="envState">读取中…</td></tr>
</table>
<table width="100%" border="1" align="center" cellpadding="4" cellspacing="0" bordercolor="#6b8fa3" class="FormTable" style="margin-top:8px;">
<thead><tr><td colspan="2">基本设置</td></tr></thead>
<tr><th>启用 FullCone NAT</th><td><input id="fullcone_enable" type="checkbox" /></td></tr>
<tr><th>作用范围</th><td><select id="fullcone_scope" class="input_option" onchange="toggleScope();"><option value="clients">指定 IP</option><option value="all">全部内网设备</option></select></td></tr>
<tr id="clientRow"><th>指定内网 IP</th><td><input id="fullcone_clients" maxlength="511" class="input_32_table" placeholder="192.168.50.10, 192.168.50.11" /><span class="hint">逗号或空格分隔</span></td></tr>
<tr><th>随机源端口</th><td><input id="fullcone_random" type="checkbox" onchange="toggleRandom();" /></td></tr>
<tbody id="randomRows">
<tr><th>UDP 端口范围</th><td><input id="fullcone_port_start" maxlength="5" class="input_6_table" /> - <input id="fullcone_port_end" maxlength="5" class="input_6_table" /></td></tr>
<tr><th>随机模式</th><td><select id="fullcone_rand_method" class="input_option"><option value="1">--random</option><option value="2">--random-fully</option></select></td></tr>
</tbody>
<tr><th>NAT 回环 (Hairpin)</th><td><input id="fullcone_hairpin" type="checkbox" /></td></tr>
</table>
<div class="buttons">
<input class="button_gen" type="button" value="应用本页设置" onclick="submitAction('restart_fullcone',12);" />
<input class="button_gen" type="button" value="停止" onclick="submitAction('stop_fullcone',6);" />
<input class="button_gen" type="button" value="STUN 自检" onclick="submitAction('start_fullcone_detect',14);" />
<input class="button_gen" type="button" value="刷新" onclick="refreshLog();refreshFullconeStatus();" />
</div>
<table width="100%" border="1" align="center" cellpadding="4" cellspacing="0" bordercolor="#6b8fa3" class="FormTable" style="margin-top:8px;"><thead><tr><td>日志</td></tr></thead><tr><td><pre id="log"></pre></td></tr></table>
</td>
</tr>
</tbody>
</table>
</td>
</tr>
</table>
</td>
</tr>
</table>
<div id="footer"></div>
<form id="applyForm" method="post" action="/start_apply.htm" target="hidden_frame">
<input type="hidden" name="current_page" id="current_page" value="" /><input type="hidden" name="next_page" id="next_page" value="" />
<input type="hidden" name="action_mode" value="apply" /><input type="hidden" name="action_script" id="action_script" value="restart_fullcone" />
<input type="hidden" name="action_wait" id="action_wait" value="10" /><input type="hidden" name="amng_custom" id="amng_custom" value="" />
</form><iframe name="hidden_frame" id="hidden_frame" style="display:none"></iframe>
</body></html>
