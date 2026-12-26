/* eslint-disable @typescript-eslint/no-unused-expressions -- playwright-cli evaluates this file as an expression. */
async (page) => {
  const origin = new URL(page.url());
  if (origin.hostname !== "127.0.0.1" && origin.hostname !== "localhost") {
    throw new Error("Open the local static export before running this check.");
  }

  let analyticsRequests = 0;
  await page.route("https://www.clarity.ms/tag/**", async (route) => {
    analyticsRequests++;
    await route.fulfill({ contentType: "application/javascript", body: "" });
  });
  await page.goto(new URL("/", origin).href);
  await page.evaluate(() => localStorage.clear());
  await page.reload();
  await page.getByRole("button", { name: "Odmietnuť" }).click();

  const settings = page.getByRole("button", { name: "Nastavenia analytiky" });
  const dialog = page.getByRole("dialog", { name: "Voliteľná analytika" });
  const firstDocument = await page.evaluateHandle(() => document);
  for (const path of ["/privacy/", "/terms/", "/security/", "/"]) {
    const footer = page.getByRole("contentinfo");
    await footer.locator(`a[href="${path}"]`).click();
    await page.waitForURL(new URL(path, origin).href);
    if (!await page.evaluate((original) => document === original, firstDocument)) {
      throw new Error(`${path} was loaded instead of using client navigation.`);
    }
    await footer.getByRole("button", { name: "Nastavenia analytiky" }).waitFor({ timeout: 3000 });
    await settings.click();
    await dialog.waitFor();
    await page.keyboard.press("Escape");
    await dialog.waitFor({ state: "hidden" });
    if (!await settings.evaluate((button) => document.activeElement === button)) {
      throw new Error(`${path} did not restore focus to the analytics settings.`);
    }
  }
  if (analyticsRequests !== 0) throw new Error("Analytics loaded without consent.");

  await settings.click();
  await Promise.all([
    page.waitForResponse("https://www.clarity.ms/tag/**"),
    page.getByRole("button", { name: "Povoliť analytiku" }).click(),
  ]);
  await settings.click();
  await Promise.all([
    page.waitForEvent("load"),
    page.getByRole("button", { name: "Odmietnuť" }).click(),
  ]);
  await settings.waitFor();
  if (analyticsRequests !== 1) throw new Error("Analytics loaded again after revocation.");
}
