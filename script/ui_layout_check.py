#!/usr/bin/env python3
"""Optional read-only UI smoke test for a running development Rails server.

Install: python3 -m pip install playwright
          python3 -m playwright install chromium webkit
Run: python3 script/ui_layout_check.py --base-url http://localhost:3000
     --wizard-path /clients/1/service_notes/1/edit
Use a test account. Login is the only form submitted; no records are modified.
"""
import argparse
import getpass
import os
from pathlib import Path
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright


PUBLIC_PAGES = ("/", "/users/sign_in", "/users/sign_up", "/users/password/new")
PAGES = (
    "/appointments/calendar", "/appointments/new", "/appointments/all",
    "/clients", "/clients/new", "/admin", "/services", "/services/new",
    "/formula_products", "/formula_products/new",
    "/formula_products/new?category=color",
    "/formula_products/new?category=oxidant",
    "/formula_products/new?category=additive",
    "/formula_products/new?category=unknown",
    "/care_products", "/care_products/new", "/analytics?tab=income",
    "/analytics?tab=expenses", "/analytics?tab=balance", "/expenses/new",
    "/settings", "/users/edit", "/settings/subscription",
)


def check_page(page, path, base_url, *, signed_in, screenshot_dir=None):
    response = page.goto(base_url + path, wait_until="domcontentloaded")
    assert response and response.ok, f"{path}: HTTP {response.status if response else 'unknown'}"
    if signed_in:
        page.locator(".bottom-nav").wait_for(state="visible")
        assert not urlsplit(page.url).path.endswith("/sign_in"), f"{path}: redirected to login"
    else:
        page.locator(".login__input").first.wait_for(state="visible")

    # Capture the rendered page even when a layout assertion fails.
    if screenshot_dir:
        name = path.strip("/").replace("/", "-").replace("?", "-").replace("=", "-") or "home"
        page.screenshot(path=str(screenshot_dir / f"{name}.png"))

    result = page.evaluate("""() => ({
      viewport: document.documentElement.clientWidth,
      scrollWidth: document.documentElement.scrollWidth
    })""")
    assert result["scrollWidth"] <= result["viewport"] + 1, f"{path}: horizontal overflow {result}"
    if path in ("/clients", "/formula_products", "/appointments/all"):
        scroll_state = page.evaluate("""() => ({
          viewportHeight: window.innerHeight,
          documentHeight: document.documentElement.scrollHeight,
          innerScrollable: [...document.querySelectorAll(
            ".client-list, .scrollable-service-list, .appointments-scroll-content"
          )].some(el => el.scrollHeight > el.clientHeight + 1 &&
                        getComputedStyle(el).overflowY === "auto")
        })""")
        assert not (scroll_state["innerScrollable"] and
                    scroll_state["documentHeight"] > scroll_state["viewportHeight"] + 2), (
            f"{path}: competing document and list scrollbars {scroll_state}"
        )
    if path == "/appointments/all":
        list_bounds = page.locator(".appointments-scroll-content").bounding_box()
        filter_bounds = page.locator(".analytics-floating-filter-button").bounding_box()
        assert list_bounds and filter_bounds
        assert list_bounds["y"] + list_bounds["height"] <= filter_bounds["y"] + 1, (
            "history filter overlaps the list actions"
        )
    if path in ("/", "/settings"):
        selector = ".language-select" if path == "/" else ".settings-language-select"
        field = page.locator(selector)
        assert field.count() == 1, f"{path}: language selector missing"
        bounds = field.bounding_box()
        font_size = field.evaluate("el => parseFloat(getComputedStyle(el).fontSize)")
        assert bounds and bounds["height"] >= 45, (
            f"{path}: language selector too short: {bounds}, font={font_size}px"
        )
        assert font_size >= 16, f"{path}: language selector font too small: {font_size}px"


def check_wizard(page, path, base_url, screenshot_dir=None):
    check_page(page, path, base_url, signed_in=True)
    items = page.locator(".wizard-nav .wiz-item")
    assert items.count() == 6, "expected six wizard steps"
    for index in range(6):
        item = items.nth(index)
        item.click()
        assert item.evaluate("el => el.classList.contains('active')"), f"step {index} did not activate"
        bounds = item.bounding_box()
        assert bounds and bounds["x"] >= 0
        assert bounds["x"] + bounds["width"] <= page.viewport_size["width"] + 1
        assert bounds["height"] >= 43, "wizard navigation touch target too short"
        nav = page.locator(".bottom-nav").bounding_box()
        bottom = page.locator(".wizard-bottom").bounding_box()
        assert bottom and nav and bottom["y"] + bottom["height"] <= nav["y"] + 1, "wizard footer overlaps navigation"
        assert page.locator(".wizard-step.active").count() == 1
        if screenshot_dir:
            page.screenshot(path=str(screenshot_dir / f"wizard-{index}.png"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-url", default="http://localhost:3000")
    parser.add_argument("--wizard-path", help="Existing editable service note on the test account")
    parser.add_argument("--screenshots", type=Path, help="Optional private screenshot directory")
    args = parser.parse_args()
    base_url = args.base_url.rstrip("/")
    email = os.environ.get("COLORIST_EMAIL") or input("Test account email: ")
    password = os.environ.get("COLORIST_PASSWORD") or getpass.getpass("Password: ")
    failures = []
    with sync_playwright() as playwright:
        for engine in ("chromium", "webkit"):
            browser = getattr(playwright, engine).launch()
            try:
                for width in (320, 390, 430, 768, 1440):
                    profile = "Pixel 7" if engine == "chromium" else "iPhone 13"
                    options = dict(playwright.devices[profile]) if width <= 430 else {}
                    options.pop("default_browser_type", None)
                    options["viewport"] = {"width": width, "height": 844 if width <= 430 else 900}
                    context = browser.new_context(**options)
                    shots = None
                    if args.screenshots:
                        shots = args.screenshots / f"{engine}-{width}"
                        shots.mkdir(parents=True, exist_ok=True)
                    try:
                        page = context.new_page()
                        for path in PUBLIC_PAGES:
                            try:
                                check_page(page, path, base_url, signed_in=False, screenshot_dir=shots)
                            except Exception as error:
                                failures.append(f"{engine}/{width} {path}: {error}")
                        page.goto(base_url + "/users/sign_in", wait_until="domcontentloaded")
                        page.locator('input[name="user[login]"]').fill(email)
                        page.locator('input[name="user[password]"]').fill(password)
                        page.locator('form.login [type="submit"]').click()
                        page.locator(".bottom-nav").wait_for(state="visible")
                        for path in PAGES:
                            try:
                                check_page(page, path, base_url, signed_in=True, screenshot_dir=shots)
                            except Exception as error:
                                failures.append(f"{engine}/{width} {path}: {error}")
                        if args.wizard_path:
                            check_wizard(page, args.wizard_path, base_url, shots)
                        print(f"Checked {engine}/{width}")
                    except Exception as error:
                        failures.append(f"{engine}/{width}: {error}")
                    finally:
                        context.close()
            finally:
                browser.close()
    if not args.wizard_path:
        print("Wizard skipped; pass --wizard-path to test its six steps.")
    for failure in failures:
        print("FAIL:", failure)
    raise SystemExit(bool(failures))


if __name__ == "__main__":
    main()
