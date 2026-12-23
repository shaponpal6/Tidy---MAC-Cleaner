// node test.mjs   (no network: Gumroad and the mail service are faked)
import assert from "node:assert/strict";
import { createHmac, generateKeyPairSync } from "node:crypto";
import { fulfil, validSignature } from "./worker.js";

const { privateKey, publicKey } = generateKeyPairSync("ed25519");
const raw = (key, type) => key.export({ format: "der", type }).subarray(-32).toString("base64");

const now = Date.now(), t = String(Math.floor(now / 1000)), body = "sale_id=abc";
const header = `t=${t},v1=${createHmac("sha256", "secret").update(`${t}.${body}`).digest("hex")}`;
assert.equal(await validSignature(header, body, "secret", now), true);
assert.equal(await validSignature(header, body + "x", "secret", now), false);
assert.equal(await validSignature(header, body, "secret", now + 600_000), false);
assert.equal(await validSignature(null, body, "secret", now), false);

let mail;
const sale = { email: "buyer@example.com", full_name: "Test Buyer", created_at: "2026-12-24T10:00:00.000Z" };
const fake = (extra = {}) => async (url, options) => {
  if (url.includes("gumroad")) return Response.json({ success: true, sale: { ...sale, ...extra } });
  mail = JSON.parse(options.body);
  return new Response("{}");
};
const env = { LICENSE_PRIVATE_KEY: raw(privateKey, "pkcs8"), GUMROAD_ACCESS_TOKEN: "x", RESEND_API_KEY: "x", FROM_EMAIL: "a@example.com" };

assert.equal(await fulfil("abc", env, fake({ refunded: true })), "not eligible");
assert.equal(await fulfil("abc", env, fake()), "sent");
assert.equal(mail.to, "buyer@example.com");
// Printed so the app's own checker can be run against it.
console.log(raw(publicKey, "spki"));
console.log(mail.text.match(/TIDY-[\w.-]+/)[0]);
