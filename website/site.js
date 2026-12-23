const root = document.documentElement;
function setLang(l) { root.lang = l; localStorage.setItem("lang", l); }
setLang(localStorage.getItem("lang") || (navigator.language.startsWith("bn") ? "bn" : "en"));
document.getElementById("lang").onclick = () => setLang(root.lang === "en" ? "bn" : "en");
const c = window.TIDY;
for (const [key, url] of [["buy", c.buyURL], ["download", c.downloadURL], ["email", c.email && "mailto:" + c.email]])
  document.querySelectorAll("[data-link=" + key + "]").forEach(a => url ? a.href = url : a.classList.add("off"));
document.querySelectorAll("[data-value]").forEach(e => e.textContent = c[e.dataset.value] || "—");
