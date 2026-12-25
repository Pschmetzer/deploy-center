// A click path for `deploys verify <project> --script examples/click-path.cjs`: copy it, change the steps to yours.
// It gets DEPLOYS_URL; exit 0 means the path works. It needs `deploys site-walk setup` (the browser driver) and Chrome.
// What it does happens on the live site: use a test account and stop before anything is bought or sent.
const { chromium } = require("playwright-core");

(async () => {
  const browser = await chromium.launch(process.env.CHROME_PATH ? { executablePath: process.env.CHROME_PATH } : { channel: "chrome" });
  try {
    const page = await browser.newPage();
    await page.goto(process.env.DEPLOYS_URL, { waitUntil: "load" });
    await page.getByRole("link", { name: "Shop" }).click();
    await page.getByRole("button", { name: "Add to cart" }).first().click();
    await page.getByText("1 item in your cart").waitFor({ timeout: 10000 });
  } finally {
    await browser.close();
  }
})().catch((e) => { console.error(e.message.split("\n")[0]); process.exit(1); });
