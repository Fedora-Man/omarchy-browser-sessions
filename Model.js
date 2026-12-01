.pragma library

// Hyprland window classes per browser. Keep in sync with bin/browser-sessions.
var BROWSERS = [
  { key: "firefox", name: "Firefox", classes: ["firefox", "org.mozilla.firefox"], glyph: "󰈹" },
  { key: "chromium", name: "Chromium", classes: ["chromium"], glyph: "󰊯" },
  { key: "brave", name: "Brave", classes: ["brave-browser"], glyph: "󰖟" },
  { key: "chrome", name: "Google Chrome", classes: ["google-chrome"], glyph: "󰊯" },
  { key: "vivaldi", name: "Vivaldi", classes: ["vivaldi-stable"], glyph: "󰖟" },
  { key: "edge", name: "Microsoft Edge", classes: ["microsoft-edge"], glyph: "󰇩" },
  { key: "librewolf", name: "LibreWolf", classes: ["librewolf"], glyph: "󰈹" },
  { key: "zen", name: "Zen", classes: ["zen"], glyph: "󰖟" }
]

// Chromium-family --app windows (Omarchy web apps): chrome-<site>-Default,
// brave-<site>-Profile_1, ...
var WEB_APP_RE = /^(chrome|brave|msedge|vivaldi)-.+-(Default|Profile_\d+)$/

function browserForClass(cls) {
  var c = String(cls || "")
  for (var i = 0; i < BROWSERS.length; i++)
    if (BROWSERS[i].classes.indexOf(c) !== -1) return BROWSERS[i]
  return null
}

function isWebApp(cls) {
  return WEB_APP_RE.test(String(cls || ""))
}

// "chrome-teams.microsoft.com__-Default" -> "teams.microsoft.com"
function webAppSite(cls) {
  var m = String(cls || "").match(/^[a-z]+-(.+?)__.*$/) || String(cls || "").match(/^[a-z]+-(.+)-(Default|Profile_\d+)$/)
  return m ? m[1].replace(/_/g, "/") : String(cls || "")
}

function browserByKey(key) {
  for (var i = 0; i < BROWSERS.length; i++) if (BROWSERS[i].key === key) return BROWSERS[i]
  return null
}

// Browser window titles end in " - Chromium", " — Mozilla Firefox", ...
function stripBrowserSuffix(title) {
  return String(title || "").replace(/\s+[-—–]\s+(Chromium|Brave|Google Chrome|Mozilla Firefox|Firefox|Vivaldi|Microsoft​? Edge|LibreWolf|Zen Browser)$/i, "")
}

function normAddress(addr) {
  return String(addr || "").toLowerCase().replace(/^0x/, "")
}

function plural(n, word) {
  return n + " " + word + (n === 1 ? "" : "s")
}

function relativeTime(iso, nowMs) {
  var t = Date.parse(iso)
  if (!isFinite(t)) return ""
  var s = Math.max(0, Math.floor((nowMs - t) / 1000))
  if (s < 60) return "just now"
  if (s < 3600) return Math.floor(s / 60) + " min ago"
  if (s < 86400) return plural(Math.floor(s / 3600), "hour") + " ago"
  if (s < 86400 * 30) return plural(Math.floor(s / 86400), "day") + " ago"
  return new Date(t).toLocaleDateString()
}

function absoluteTime(iso) {
  var t = Date.parse(iso)
  if (!isFinite(t)) return ""
  var d = new Date(t)
  var days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  var months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
  function pad(n) { return n < 10 ? "0" + n : "" + n }
  return days[d.getDay()] + " " + d.getDate() + " " + months[d.getMonth()] + " " + d.getFullYear()
      + ", " + pad(d.getHours()) + ":" + pad(d.getMinutes())
}

function shellQuote(s) {
  return "'" + String(s).replace(/'/g, "'\\''") + "'"
}

// Key for spotting duplicate tabs: the same page regardless of http/https,
// "www.", a trailing slash or the #fragment. Internal pages (new tab,
// about:blank) are never duplicates.
function dupKey(url) {
  var u = String(url || "")
  if (!/^(https?|file|ftp):/i.test(u)) return ""
  u = u.replace(/#.*$/, "")
  var m = u.match(/^([a-z]+):\/\/([^\/?]*)(.*)$/i)
  if (!m) return u
  var host = m[2].toLowerCase().replace(/^www\./, "")
  var rest = m[3].replace(/\/+(\?|$)/, "$1")
  return (m[1].toLowerCase() === "file" ? "file" : "web") + "://" + host + rest
}

// The site a URL belongs to, for grouping tabs: the registrable domain
// ("mail.google.com" -> "google.com", "www.service.gov.uk" ->
// "service.gov.uk"); IP addresses and single-label hosts stay whole.
var SECOND_LEVEL = ["co", "com", "org", "net", "gov", "edu", "ac", "gob", "mil", "ne", "or", "go", "nic"]

function siteOf(url) {
  var m = String(url || "").match(/^(https?|ftp):\/\/([^\/?#:]+)/i)
  if (!m) return ""
  var host = m[2].toLowerCase().replace(/^www\./, "")
  if (/^[\d.]+$/.test(host) || host.indexOf(".") === -1) return host
  var parts = host.split(".")
  var n = parts.length >= 3 && parts[parts.length - 1].length === 2
      && SECOND_LEVEL.indexOf(parts[parts.length - 2]) !== -1 ? 3 : 2
  return parts.slice(-n).join(".")
}

// Omarchy gives each monitor its own block of ten Hyprland workspaces (the
// first monitor 1-10, the next 11-20, ...) and the bar labels every block
// 1-10. Show the bar's number: Hyprland workspace 16 is "6 · monitor 2".
function workspaceLabel(name) {
  var s = String(name || "")
  if (!/^\d+$/.test(s)) return "Workspace " + s
  var id = parseInt(s, 10)
  if (id <= 10) return "Workspace " + id
  return "Workspace " + ((id - 1) % 10 + 1) + " · monitor " + (Math.floor((id - 1) / 10) + 1)
}
