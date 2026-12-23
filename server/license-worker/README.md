# বিক্রি হলেই লাইসেন্স key পাঠানোর সার্ভার

Gumroad-এ বিক্রি → এই Worker → ক্রেতার ইমেইলে key। **এখনো কোথাও চালু করা হয়নি।**

## চালু করতে (আপনাকে করতে হবে)
1. Cloudflare আর [Resend](https://resend.com) অ্যাকাউন্ট; Resend-এ নিজের ডোমেইন যাচাই।
2. Gumroad → Settings → Advanced: access token (`view_sales`) বানান, Ping URL দিন, ping signing চালু করে secret নিন।
3. এই ফোল্ডারে গোপন মানগুলো দিন (কখনো ফাইলে বা git-এ লিখবেন না):
   ```bash
   npx wrangler secret put LICENSE_PRIVATE_KEY
   ```
   একইভাবে `GUMROAD_ACCESS_TOKEN`, `GUMROAD_PING_SECRET`, `GUMROAD_PRODUCT_ID`, `RESEND_API_KEY`, `FROM_EMAIL`।
4. ```bash
   npx wrangler deploy
   ```
5. Gumroad থেকে একটা টেস্ট কেনাকাটা করে key এসেছে কিনা, অ্যাপে activate হয় কিনা দেখুন।

## জানা সীমা
- রিফান্ড হলে আগে পাঠানো key বাতিল হয় না (অ্যাপ অফলাইনে যাচাই করে)।
- এক key কয়টা Mac-এ চলবে তার কোনো সীমা নেই।
- ইমেইল না গেলে Worker-এর লগে sale id থাকবে; হাতে `swift run tidy-license issue` দিয়ে key পাঠান।

## পরীক্ষা
```bash
node test.mjs
```
