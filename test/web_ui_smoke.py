from __future__ import annotations

import json
import time
from pathlib import Path

from playwright.sync_api import sync_playwright


ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "submission" / "evidence"
OUT.mkdir(parents=True, exist_ok=True)


def wait_for_text(page, selector: str, expected: str) -> str:
    deadline = time.monotonic() + 60
    text = ""
    while time.monotonic() < deadline:
        text = page.locator(selector).inner_text().strip()
        if expected in text:
            return text
        page.wait_for_timeout(100)
    raise AssertionError(f"{selector} did not contain {expected!r}; got {text!r}")


with sync_playwright() as p:
    browser = p.chromium.launch(headless=True)
    page = browser.new_page(viewport={"width": 1440, "height": 1000}, device_scale_factor=1)
    console_errors: list[str] = []
    page_errors: list[str] = []
    page.on("console", lambda message: console_errors.append(message.text) if message.type == "error" else None)
    page.on("pageerror", lambda error: page_errors.append(str(error)))

    page.goto("http://127.0.0.1:8886", wait_until="networkidle")
    page.locator("#run").click()
    wait_for_text(page, "#status", "回放")
    trace_events = page.locator("#trace .event").count()
    ast_nodes = page.locator("#ast .ast-node").count()
    assert trace_events > 0, trace_events
    assert ast_nodes > 0, ast_nodes
    page.locator("#next").click()
    stepped_position = page.locator("#playback-position").inner_text().strip()
    assert stepped_position.startswith("事件 1 /"), stepped_position

    page.locator('[data-attack="output"]').click()
    wait_for_text(page, "#status", "回放")
    termination = page.locator("#termination").inner_text()
    assert "输出预算" in termination, termination
    assert page.locator("#budget-output").inner_text().strip() != "—"

    page.screenshot(path=str(OUT / "execution-replay-desktop.png"), full_page=True)
    page.set_viewport_size({"width": 390, "height": 844})
    page.wait_for_timeout(250)
    overflow = page.evaluate("document.documentElement.scrollWidth - window.innerWidth")
    assert overflow <= 1, f"mobile horizontal overflow: {overflow}"
    page.screenshot(path=str(OUT / "execution-replay-mobile.png"), full_page=True)

    assert not console_errors, console_errors
    assert not page_errors, page_errors
    result = {
        "trace_events": trace_events,
        "ast_nodes": ast_nodes,
        "first_step": stepped_position,
        "output_attack_termination": termination,
        "mobile_overflow_px": overflow,
        "console_errors": console_errors,
        "page_errors": page_errors,
        "screenshots": [
            "submission/evidence/execution-replay-desktop.png",
            "submission/evidence/execution-replay-mobile.png",
        ],
    }
    (OUT / "execution-replay-browser.json").write_text(
        json.dumps(result, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(json.dumps(result, ensure_ascii=False, indent=2))
    browser.close()
