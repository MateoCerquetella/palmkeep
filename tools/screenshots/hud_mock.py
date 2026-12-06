"""Paints a stand-in for HUDView (the SwiftUI glass panel behind the board) from a snapshot's
game state, at 2 px per point. Layout and font sizes follow HUDView.swift and visionOS defaults,
so the 3D render shows the panel at its real size (560 pt wide) and position.
    python tools/screenshots/hud_mock.py shots/<name>.json out/hud_<name>.png"""
import json, sys, textwrap
from PIL import Image, ImageDraw, ImageFont

PX = 2  # pixels per point
W = 560
PAD = 24
FONT_DIR = "/usr/share/fonts/noto/"


def font(size, weight="Regular"):
    return ImageFont.truetype(FONT_DIR + f"NotoSans-{weight}.ttf", int(size * PX))


F = {
    "title2b": font(22, "Bold"), "title3": font(20), "title3b": font(20, "Bold"), "headline": font(17, "Bold"),
    "body": font(17), "bodyb": font(17, "Bold"), "callout": font(16), "calloutb": font(16, "Bold"), "caption": font(12),
}
SYM = ImageFont.truetype("/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", int(17 * PX))  # stands in for SF Symbols
WHITE = (255, 255, 255, 255)
SECONDARY = (255, 255, 255, 150)
ORANGE = (255, 159, 10, 255)
YELLOW = (255, 214, 10, 255)
GREEN = (48, 209, 88, 255)
RED = (255, 69, 58, 255)
CYAN = (100, 210, 255, 255)
PURPLE = (191, 90, 242, 255)
BLUE = (10, 132, 255, 255)


class Panel:
    def __init__(self):
        self.img = Image.new("RGBA", (W * PX, 2000 * PX), (0, 0, 0, 0))
        self.d = ImageDraw.Draw(self.img)
        self.y = PAD

    def text(self, s, f, color=WHITE, x=PAD, width=W - 2 * PAD, gap=6):
        fnt = F[f]
        chars = max(10, int(width * PX / (fnt.size * 0.52)))
        for line in textwrap.wrap(s, chars) or [""]:
            self.d.text((x * PX, self.y * PX), line, font=fnt, fill=color)
            self.y += fnt.size / PX * 1.25
        self.y += gap

    def text_at(self, s, f, x, y, color=WHITE, anchor="la"):
        self.d.text((x * PX, y * PX), s, font=F[f], fill=color, anchor=anchor)

    def sym(self, s, x, y, color=WHITE):
        """Draws an SF Symbol stand-in glyph and returns its width in points."""
        self.d.text((x * PX, (y + 2) * PX), s, font=SYM, fill=color)
        return self.d.textlength(s, font=SYM) / PX + 6

    def bar(self, value, tint, x=PAD, width=W - 2 * PAD, height=6, gap=10):
        r = height / 2 * PX
        self.d.rounded_rectangle((x * PX, self.y * PX, (x + width) * PX, (self.y + height) * PX), r, fill=(255, 255, 255, 50))
        if value > 0:
            self.d.rounded_rectangle((x * PX, self.y * PX, (x + width * min(1, value)) * PX, (self.y + height) * PX), r, fill=tint)
        self.y += height + gap

    def button(self, label, x, y, prominent=False, enabled=True, w=None):
        fnt = F["bodyb"]
        tw = self.d.textlength(label, font=fnt) / PX
        bw = w or tw + 40
        fill = BLUE if prominent else (255, 255, 255, 40)
        if not enabled:
            fill = (255, 255, 255, 18)
        self.d.rounded_rectangle((x * PX, y * PX, (x + bw) * PX, (y + 44) * PX), 22 * PX, fill=fill)
        self.d.text(((x + bw / 2) * PX, (y + 22) * PX), label, font=fnt, fill=WHITE if enabled else SECONDARY, anchor="mm")
        return bw

    def divider(self):
        self.d.line((PAD * PX, self.y * PX, (W - PAD) * PX, self.y * PX), fill=(255, 255, 255, 60), width=PX)
        self.y += 16


def draw(state):
    p = Panel()
    # header
    dx = p.sym("◆", PAD, p.y + 2, ORANGE)
    p.text_at(f"{state['embers']}", "title2b", PAD + dx, p.y, ORANGE)
    p.text_at(state["waveTitle"], "title3b", W - PAD, p.y + 2, WHITE, anchor="ra")
    p.y += 36
    keep = state["keepHP"] / max(state["keepMaxHP"], 1)
    p.text(f"Keep {round(state['keepHP'])} / {round(state['keepMaxHP'])}", "callout", gap=4)
    p.bar(keep, GREEN if keep > 0.35 else RED, gap=16)
    # powers
    y0 = p.y
    for i, (name, charge) in enumerate((("Stone Fist", state["slamCharge"]), ("Ward", state["wardCharge"]))):
        x = PAD + i * 150
        p.sym("●" if i == 0 else "△", x, y0 - 3, CYAN if charge >= 1 else SECONDARY)
        p.text_at(name, "caption", x + 26, y0, WHITE)
        p.y = y0 + 20
        p.bar(charge, CYAN if charge >= 1 else (255, 255, 255, 140), x=x + 26, width=100, height=5, gap=0)
    p.y = y0 + 40
    if not state["handTracking"]:
        p.text("No hand tracking: look at a raider and pinch to flick it. Pinch on the board to slam, or to ward while the slam recharges.",
               "caption", SECONDARY)
    p.divider()
    phase = state["phase"]
    if phase == "tutorial":
        p.text(f"Training {state['tutorialStep'] + 1} of 3", "headline")
        p.text(state["tutorialText"], "title3")
        p.button("Skip training", PAD, p.y)
        p.button("Pause", W - PAD - 100, p.y, w=100)
        p.y += 52
    elif phase == "building":
        p.text("Build phase. Pick a defense, then look at the board and pinch to place it. Pinch one of yours to rank it up.", "callout", SECONDARY)
        p.text("Coming next", "caption", SECONDARY, gap=2)
        x = PAD
        for e in state.get("preview", []):
            label = e["title"] if e["boss"] else f"{e['count']} {e['title']}"
            if e["isNew"]:
                label += "  NEW"
            w = p.d.textlength(label, font=F["calloutb"]) / PX + 20
            if x + w > W - PAD:
                x = PAD
                p.y += 34
            p.d.rounded_rectangle((x * PX, p.y * PX, (x + w) * PX, (p.y + 28) * PX), 14 * PX,
                                  fill=(255, 255, 255, 46 if e["isNew"] else 20))
            p.text_at(label, "calloutb", x + 10, p.y + 4, YELLOW if e["isNew"] else WHITE)
            x += w + 8
        p.y += 40
        for item in state["shop"]:
            selected = state["selected"] and item["name"].lower().replace(" ", "") == state["selected"].lower()
            affordable = state["embers"] >= item["price"] and not item["soldOut"]
            top = p.y
            p.d.rounded_rectangle((PAD * PX, top * PX, (W - PAD) * PX, (top + 52) * PX), 14 * PX,
                                  fill=(10, 132, 255, 90) if selected else (255, 255, 255, 22))
            p.text_at(f"{item['name']}  ({item['owned']}/4)", "bodyb", PAD + 16, top + 14, WHITE if affordable else SECONDARY)
            tint = ORANGE if affordable else SECONDARY
            p.text_at(f"{item['price']}", "bodyb", W - PAD - 16, top + 14, tint, anchor="ra")
            p.sym("◆", W - PAD - 16 - p.d.textlength(str(item['price']), font=F["bodyb"]) / PX - 24, top + 14, tint)
            p.y = top + 60
        p.button("Mend keep (50)", PAD, p.y, enabled=state["embers"] >= 50 and state["keepHP"] < state["keepMaxHP"])
        p.button(f"Start wave {state['wave'] + 1}", W - PAD - 160, p.y, prominent=True, w=160)
        p.y += 52
    elif phase == "wave":
        p.text_at("Paused" if state["paused"] else f"{state['enemiesLeft']} raiders left", "title3b", PAD, p.y)
        p.button("Resume" if state["paused"] else "Pause", W - PAD - 110, p.y - 6, w=110)
        p.y += 44
        if state["bossHealth"] >= 0:
            dx = p.sym("♛", PAD, p.y - 2, PURPLE)
            p.text_at("The Warlord", "calloutb", PAD + dx, p.y)
            p.y += 24
            p.bar(state["bossHealth"], PURPLE)
            p.text("Too mighty to lift. Crush it, shoot it, bowl raiders into it, or Ward it.", "caption", SECONDARY)
        else:
            p.text("Fling them, crush them, ward them away.", "callout", SECONDARY)
    elif phase == "victory":
        p.text("The keep stands!", "title2b")
        p.text(f"{state['totalKills']} raiders routed. Best chain: x{state['bestChain']}.", "body", SECONDARY)
        p.button("Play again", PAD, p.y, prominent=True)
        p.y += 52
        p.button("∞ Keep going: endless waves", PAD, p.y)
        p.y += 52
    elif phase == "defeat":
        p.text("The keep has fallen", "title2b")
        p.text(f"You held out until wave {state['wave']}. Best chain: x{state['bestChain']}. Record: wave {state['recordWave']}.",
               "body", SECONDARY)
        p.button("Try again", PAD, p.y, prominent=True)
        p.y += 52
    if state["toast"]:
        p.text(state["toast"], "calloutb", YELLOW)
    if state.get("feat"):
        top = p.y
        p.d.rounded_rectangle((PAD * PX, top * PX, (W - PAD) * PX, (top + 50) * PX), 25 * PX, fill=(255, 214, 10, 46))
        p.sym("★", PAD + 14, top + 12, YELLOW)
        p.text_at(f"Feat earned: {state['feat']['title']}", "calloutb", PAD + 44, top + 6)
        p.text_at(state["feat"]["detail"], "caption", PAD + 44, top + 28, SECONDARY)
        p.y = top + 60
    h = int(p.y + PAD - 6)
    out = Image.new("RGBA", (W * PX, h * PX), (0, 0, 0, 0))
    glass = Image.new("RGBA", out.size, (0, 0, 0, 0))
    ImageDraw.Draw(glass).rounded_rectangle((0, 0, W * PX - 1, h * PX - 1), 40 * PX, fill=(58, 58, 64, 200))
    out.alpha_composite(glass)
    out.alpha_composite(p.img.crop((0, 0, W * PX, h * PX)))
    return out


if __name__ == "__main__":
    state = json.load(open(sys.argv[1]))["state"]
    draw(state).save(sys.argv[2])
