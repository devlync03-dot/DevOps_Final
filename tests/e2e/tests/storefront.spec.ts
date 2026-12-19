import { randomUUID } from "node:crypto";
import { expect, test, type Page } from "@playwright/test";

async function registerAndLogin(page: Page) {
  const email = `e2e-${randomUUID()}@example.com`;
  const password = "e2e-test-password";

  await page.goto("/register");
  await page.getByLabel("Email").fill(email);
  await page.getByLabel("Password").fill(password);
  await page.getByRole("button", { name: "Create account" }).click();
  await expect(page.getByText("Account created. You can now log in.")).toBeVisible();

  await page
    .getByRole("navigation", { name: "Main navigation" })
    .getByRole("link", { name: "Login" })
    .click();
  await expect(page).toHaveURL(/\/login$/);
  await expect(page.getByRole("heading", { name: "Login" })).toBeVisible();
  await page.getByLabel("Email").fill(email);
  await page.getByLabel("Password").fill(password);
  await page.getByRole("button", { name: "Login" }).click();
  await expect(page).toHaveURL(/\/orders$/);
  await expect(page.getByRole("heading", { name: "Order history" })).toBeVisible();
}

test("homepage shows products", async ({ page }) => {
  await page.goto("/");

  await expect(page.getByRole("heading", { name: "Products" })).toBeVisible();
  await expect(page.locator(".product-grid .card")).toHaveCount(10);
});

test("a user can register and log in", async ({ page }) => {
  await registerAndLogin(page);
  await expect(page.getByText("You have no orders yet.")).toBeVisible();
});

test("a user can add a product to the cart and place an order", async ({ page }) => {
  await registerAndLogin(page);
  await page.goto("/");

  const firstProduct = page.locator(".product-grid .card").first();
  await expect(firstProduct).toBeVisible();
  await firstProduct.getByRole("button", { name: "Add to cart" }).click();

  await page.getByRole("link", { name: "Cart" }).click();
  await expect(page.locator(".list li").first()).toBeVisible();
  await page.getByRole("link", { name: "Continue to checkout" }).click();
  await page.getByRole("button", { name: "Place order" }).click();

  await expect(page).toHaveURL(/\/orders$/);
  await expect(page.getByRole("heading", { name: /Order #/ })).toBeVisible();
});

test("all service health endpoints are available through the gateway", async ({ request }) => {
  for (const path of [
    "/api/users/health",
    "/api/products/health",
    "/api/orders/health",
    "/health",
  ]) {
    const response = await request.get(path);
    expect(response.status(), path).toBe(200);
    expect(await response.json()).toEqual({ status: "ok" });
  }
});
