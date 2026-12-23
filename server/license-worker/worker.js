// Sends a Tidy license key to each buyer. Runs as a Cloudflare Worker.
// Gumroad calls it (a "ping") after a sale; it checks the ping's signature,
// reads the sale back from Gumroad, signs a key and emails it.

const encoder = new TextEncoder();
const b64url = (bytes) =>
  btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

/** The same key format the app checks: TIDY-<payload>.<signature>. */
export async function issueKey({ name, email, issued }, privateKeyBase64) {
  const raw = Uint8Array.from(atob(privateKeyBase64.trim()), (c) => c.charCodeAt(0));
  // WebCrypto wants PKCS#8; this is the fixed header for an Ed25519 key.
  const header = Uint8Array.from("302e020100300506032b657004220420".match(/../g), (h) => parseInt(h, 16));
  const key = await crypto.subtle.importKey("pkcs8", new Uint8Array([...header, ...raw]), { name: "Ed25519" }, false, ["sign"]);
  const body = encoder.encode(JSON.stringify({
    edition: "pro", email,
    issued: new Date(issued).toISOString().replace(/\.\d{3}Z$/, "Z"), // the app rejects milliseconds
    name,
  }));
  const signature = await crypto.subtle.sign("Ed25519", key, body);
  return `TIDY-${b64url(body)}.${b64url(signature)}`;
}

export async function validSignature(header, rawBody, secret, now = Date.now()) {
  const parts = Object.fromEntries((header ?? "").split(",").map((p) => p.split("=")));
  if (!/^\d+$/.test(parts.t ?? "") || !/^[0-9a-f]{64}$/.test(parts.v1 ?? "")) return false;
  if (Math.abs(now / 1000 - Number(parts.t)) > 300) return false;
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const mac = Uint8Array.from(parts.v1.match(/../g), (h) => parseInt(h, 16));
  return crypto.subtle.verify("HMAC", key, mac, encoder.encode(`${parts.t}.${rawBody}`));
}

/** Reads the sale back from Gumroad and emails the key. Safe to run twice:
 *  the same sale always gives the same license text. */
export async function fulfil(saleId, env, send = fetch) {
  const response = await send(
    `https://api.gumroad.com/v2/sales/${encodeURIComponent(saleId)}?access_token=${env.GUMROAD_ACCESS_TOKEN}`);
  if (!response.ok) throw new Error(`Gumroad answered ${response.status}`);
  const { success, sale } = await response.json();
  if (!success || !sale) throw new Error("Sale not found");
  if (sale.refunded || sale.chargedback || sale.access_revoked) return "not eligible";
  if (env.GUMROAD_PRODUCT_ID && sale.product_id !== env.GUMROAD_PRODUCT_ID) return "other product";

  const license = await issueKey(
    { name: sale.full_name || sale.email, email: sale.email, issued: sale.created_at }, env.LICENSE_PRIVATE_KEY);
  const mail = await send("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${env.RESEND_API_KEY}`,
      "Content-Type": "application/json",
      "Idempotency-Key": `license-${saleId}`,
    },
    body: JSON.stringify({
      from: env.FROM_EMAIL,
      to: sale.email,
      subject: "Your Tidy license key",
      text: `Thank you for buying Tidy.\n\nYour license key:\n\n${license}\n\nOpen Tidy, go to Settings, paste it under License and press Activate.\n`,
    }),
  });
  if (!mail.ok) throw new Error(`Email failed: ${mail.status}`);
  return "sent";
}

export default {
  async fetch(request, env, ctx) {
    if (request.method !== "POST") return new Response("Not found", { status: 404 });
    const body = await request.text();
    if (!(await validSignature(request.headers.get("X-Gumroad-Signature"), body, env.GUMROAD_PING_SECRET))) {
      return new Response("Bad signature", { status: 401 });
    }
    const form = new URLSearchParams(body);
    const saleId = form.get("sale_id");
    if (saleId && form.get("refunded") !== "true") {
      // Gumroad waits only 5 seconds, so answer first and work afterwards.
      ctx.waitUntil(fulfil(saleId, env).catch((error) => console.error("sale", saleId, error.message)));
    }
    return new Response("ok");
  },
};
