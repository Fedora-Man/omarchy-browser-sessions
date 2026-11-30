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
