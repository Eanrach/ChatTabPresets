#!/usr/bin/env python3
"""Generate the README / store demo GIFs for ChatTabPresets v1.2.0.

These are transparently labelled *rendered UI previews*: they use the real
window geometry, colours and zhCN/enUS strings from UI.lua / Locales.lua but
are drawn offline with Pillow (no game client, no copyrighted game art).

Run from the project root with Pillow available:
    python tools/make_demo_gifs.py

Outputs (assets/screenshots/):
    demo-config-readall.zh.gif / .en.gif
    demo-login-optout.zh.gif / .en.gif
    poster-*.png (first frame / fallback still images)
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "screenshots"
OUT.mkdir(parents=True, exist_ok=True)

FONT_REG = r"C:\Windows\Fonts\msyh.ttc"
FONT_BOLD = r"C:\Windows\Fonts\msyhbd.ttc"

C = {
    "bg": (9, 11, 15),
    "panel": (17, 20, 26),
    "panel_alt": (23, 27, 34),
    "row": (22, 26, 33),
    "row_hover": (31, 36, 44),
    "row_selected": (53, 43, 25),
    "border": (66, 61, 51),
    "border_soft": (46, 51, 61),
    "border_gold": (212, 171, 92),
    "gold": (255, 212, 128),
    "gold_dim": (199, 161, 92),
    "gold_line": (212, 171, 92),
    "text": (240, 237, 230),
    "muted": (171, 178, 191),
    "dim": (122, 133, 148),
    "green": (148, 224, 163),
    "checkbox": (18, 22, 29),
    "checkbox_border": (84, 91, 104),
    "button": (32, 39, 51),
    "button_hover": (47, 54, 67),
    "button_border": (86, 93, 108),
    "primary": (140, 104, 46),
    "primary_hover": (170, 128, 58),
    "primary_border": (255, 212, 128),
    "disabled": (24, 29, 37),
    "disabled_text": (95, 102, 114),
}

_fonts: dict[tuple[int, bool], ImageFont.FreeTypeFont] = {}


def font(size: int, bold: bool = False):
    key = (size, bold)
    if key not in _fonts:
        _fonts[key] = ImageFont.truetype(FONT_BOLD if bold else FONT_REG, size)
    return _fonts[key]


def text(draw, xy, value, *, size=11, bold=False, fill=None, anchor="la"):
    draw.text(xy, str(value), font=font(size, bold), fill=fill or C["text"], anchor=anchor)


def wrap(text_value: str, active_font, max_width: int):
    """Pixel wrap that works for both CJK (per-char) and Latin (word) text."""
    import re

    tokens = re.findall(r"[A-Za-z0-9_@:%+./\\'’\-]+|\s+|[^\x00-\x7f]|.", text_value)
    lines, current = [], ""
    for token in tokens:
        if token == "\n":
            lines.append(current.rstrip())
            current = ""
            continue
        candidate = current + token
        if current and active_font.getlength(candidate) > max_width:
            lines.append(current.rstrip())
            current = token.lstrip()
        else:
            current = candidate
    lines.append(current.rstrip())
    return lines


def draw_text_block(draw, x, y, value, width, *, size=11, bold=False, fill=None, line_h=None):
    f = font(size, bold)
    line_h = line_h or int(size * 1.55)
    for raw in value.split("\n"):
        for line in wrap(raw, f, width):
            draw.text((x, y), line, font=f, fill=fill or C["text"])
            y += line_h
    return y


def box(draw, rect, *, fill, outline=None, width=1, radius=0):
    x0, y0, x1, y1 = rect
    if radius:
        draw.rounded_rectangle((x0, y0, x1, y1), radius=radius, fill=fill, outline=outline, width=width)
    else:
        draw.rectangle((x0, y0, x1, y1), fill=fill, outline=outline, width=width)


def button(draw, rect, label, *, hover=False, pressed=False, primary=False, disabled=False, size=11):
    x0, y0, x1, y1 = rect
    if pressed:
        y0 += 1
        y1 += 1
    if disabled:
        fill, outline, color = C["disabled"], C["border_soft"], C["disabled_text"]
    elif primary:
        fill = C["primary_hover"] if hover else C["primary"]
        outline, color = C["primary_border"], (255, 246, 228)
    else:
        fill = C["button_hover"] if hover else C["button"]
        outline, color = (C["gold_dim"] if hover else C["button_border"]), C["text"]
    box(draw, (x0, y0, x1, y1), fill=fill, outline=outline, width=1, radius=5)
    text(draw, ((x0 + x1) / 2, (y0 + y1) / 2), label, size=size, bold=primary, fill=color, anchor="mm")


def checkbox(draw, x, y, checked, *, active=True, size=14):
    outline = C["gold_dim"] if checked else C["checkbox_border"]
    if not active:
        outline = (60, 64, 74)
    draw.rounded_rectangle((x, y, x + size - 1, y + size - 1), radius=3, fill=C["checkbox"], outline=outline, width=1)
    if checked:
        draw.line((x + 3, y + 7, x + 6, y + 10, x + 11, y + 4), fill=C["gold"], width=2)


def cursor(draw, x, y, *, pressed=False):
    pts = [(0, 0), (0, 19), (5, 14), (9, 22), (12, 20.5), (8, 12.5), (15, 12.5)]
    shifted = [(x + px, y + py + (1 if pressed else 0)) for px, py in pts]
    draw.polygon([(px + 1, py + 1) for px, py in shifted], fill=(0, 0, 0))
    draw.polygon(shifted, fill=(255, 250, 235))
    draw.line(shifted + [shifted[0]], fill=(15, 18, 24), width=1)


ZH = {
    "window_title": "聊天标签预设",
    "subtitle": "按你的习惯预设聊天消息与频道；同账号角色首次加载时按需应用。不保存颜色、字体、尺寸与位置。",
    "list_header": "预设标签页",
    "general": "原综合页",
    "tabs": ["战利品", "剧情", "团队"],
    "add": "+ 添加标签页",
    "editor_general": "编辑原综合页",
    "editor_tab": "编辑：战利品",
    "name_label": "标签页名称",
    "name_hint": "最多 32 字节（约 10 个汉字）；不能使用“记录”等保留关键词。",
    "general_note": "综合页是默认聊天窗口。应用时保留原标签名称与位置，只更新消息类型与频道。",
    "up": "上移",
    "down": "下移",
    "delete": "删除标签页",
    "msg_header": "消息类型",
    "msg_hint": "勾选此标签页要接收的聊天内容。",
    "chan_header": "聊天频道",
    "chan_hint": "仅显示已加入的频道；未加入的跳过。",
    "read_all": "读取全部标签页",
    "read_selected": "读取当前选中标签页",
    "save": "保存预设",
    "discard": "放弃更改",
    "close": "关闭",
    "apply_group": "应用到当前角色：",
    "apply_buttons": ["应用全部（删除其他）", "应用全部（仅新增）", "应用选中（删除其他）", "应用选中（仅新增）"],
    "status_initial": "当前角色已应用已保存的预设。",
    "status_read": "已读取全部标签页：综合页已更新、同名更新 3 个（战利品、剧情、团队）；尚未保存",
    "summary_tab_fmt": "%d 类消息 · %d 个频道",
    "msg_labels": ["说", "喊", "表情", "密语", "战网密语", "小队", "小队队长", "团队", "团队领袖", "团队警告", "副本", "副本领袖", "公会", "官员", "公会 Discord", "公会成就", "成就", "社区频道"],
    "channels": ["新手聊天", "本地防务", "交易", "寻求组队"],
    "automode_caption": "聊天标签预设 · 配置界面：一键读取全部标签页",
    "login_title": "当前标签页与已保存的预设不一致",
    "login_body": "登录时检测到当前角色的聊天标签页设置与已保存的预设不一致（预设包含 3 个新标签页）。\n\n将执行：\n• 按预设更新原“综合”页的消息类型与频道\n• 保留内置“战斗记录”页和名称含“记录 / History / Log”的标签页\n• 删除当前 3 个可删除标签页（旧窗口里显示的聊天历史会随之清除）\n• 按预设创建 3 个新标签页\n• 额外保留的记录类标签页：记录\n\n• 一键应用：按已保存的预设更新当前角色的标签页。\n• 不应用：保持当前标签页不变，本角色以后登录不再弹窗提醒，只在聊天框显示提示。\n\n输入 /ctp 可查看或修改预设。",
    "btn_apply": "一键应用",
    "btn_skip": "不应用",
    "login_cap_1": "登录时自动检测：当前标签页 ≠ 已保存的预设",
    "login_cap_2": "选择「不应用」：保持当前标签页不变",
    "login_cap_3": "以后登录不再弹窗，只在聊天框提示",
    "login_hint": "ChatTabPresets 已加载。输入 /ctp 可打开聊天标签预设配置界面，输入 /ctp help 查看命令。",
    "chat_skipped": "已选择不应用：当前标签页保持不变，以后登录不再弹窗提醒。输入 /ctp 可打开配置并手动应用。",
    "mismatch_declined": "当前标签页设置与已保存的预设不一致；已按你的选择不再弹窗提醒。输入 /ctp 可打开配置并手动应用。",
    "chat_header_after": "聊天框 · 刚才选择了「不应用」",
    "chat_header_next": "聊天框 · 下次登录（不再弹窗）",
    "chat_panel_title": "聊天框",
}

EN = {
    "window_title": "ChatTabPresets",
    "subtitle": "Preset chat messages and channels per tab; apply per character on first login. Colours, fonts, sizes and positions are not saved.",
    "list_header": "PRESET TABS",
    "general": "Original General tab",
    "tabs": ["Loot", "Story", "Raid"],
    "add": "+ Add tab",
    "editor_general": "Edit the original General tab",
    "editor_tab": "Edit: Loot",
    "name_label": "TAB NAME",
    "name_hint": "Up to 32 bytes; reserved words such as Record, History and Log are not allowed.",
    "general_note": "The General tab is the default chat window. Applying a preset keeps its name and position and only updates its messages and channels.",
    "up": "Up",
    "down": "Down",
    "delete": "Delete tab",
    "msg_header": "MESSAGE TYPES",
    "msg_hint": "Choose what this tab should receive.",
    "chan_header": "CHAT CHANNELS",
    "chan_hint": "Joined only; missing channels are skipped.",
    "read_all": "Read all tabs",
    "read_selected": "Read selected tab",
    "save": "Save preset",
    "discard": "Discard changes",
    "close": "Close",
    "apply_group": "Apply to this character:",
    "apply_buttons": ["Apply all (delete others)", "Apply all (add only)", "Apply selected (delete others)", "Apply selected (add only)"],
    "status_initial": "This character has applied the saved preset.",
    "status_read": "Read all tabs: General updated, same-name updated: 3 (Loot, Story, Raid); not saved yet",
    "summary_tab_fmt": "%d message types · %d channels",
    "msg_labels": ["Say", "Yell", "Emote", "Whisper", "Battle.net Whisper", "Party", "Party Leader", "Raid", "Raid Leader", "Raid Warning", "Instance Chat", "Instance Leader", "Guild", "Officer", "Guild Discord", "Guild Achievement", "Achievement", "Communities Channel"],
    "channels": ["Newcomer Chat", "LocalDefense", "Trade", "LookingForGroup"],
    "automode_caption": "ChatTabPresets · configuration: read every eligible tab in one click",
    "login_title": "Current tabs differ from the saved preset",
    "login_body": "At login, this character's chat tab settings were found to differ from the saved preset (the preset has 3 new tabs).\n\nThis will:\n• Update the original General tab's messages and channels\n• Keep “Combat Log” and tabs whose names contain Record, History or Log\n• Delete 3 removable tabs (chat history shown in those windows is cleared)\n• Create 3 new tabs from the preset\n• Extra protected record tabs: History\n\n• Apply now: update this character's tabs from the saved preset.\n• Don't apply: keep the current tabs unchanged. This character will not be prompted again at login; only a chat message will remind you.\n\nUse /ctp to view or edit the preset.",
    "btn_apply": "Apply now",
    "btn_skip": "Don't apply",
    "login_cap_1": "Automatic login check: current tabs differ from the saved preset",
    "login_cap_2": "Choosing “Don't apply” keeps every current tab unchanged",
    "login_cap_3": "Future logins show only chat hints — no popup again",
    "login_hint": "ChatTabPresets is loaded. Type /ctp to open the chat tab preset configuration, or /ctp help for commands.",
    "chat_skipped": "You chose not to apply the preset: current tabs stay unchanged and this character will not be prompted at login again. Use /ctp to open the configuration and apply it manually.",
    "mismatch_declined": "Current tab settings differ from the saved preset; as you chose earlier, no popup will be shown. Type /ctp to open the configuration and apply it manually.",
    "chat_header_after": "Chat frame · just chose “Don't apply”",
    "chat_header_next": "Chat frame · next login (no popup)",
    "chat_panel_title": "Chat",
}


def draw_main_frame(loc, state, cursor_pos=None, pressed=False):
    """900x700 configuration window preview; state = initial | hover | result."""
    im = Image.new("RGB", (900, 700), C["bg"])
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, 899, 699), outline=C["border"])
    d.rectangle((0, 0, 899, 1), fill=C["border_gold"])

    text(d, (24, 13), loc["window_title"], size=19, bold=True, fill=C["gold"])
    text(d, (24, 45), loc["subtitle"], size=10, fill=C["muted"])
    # close X
    d.line((852, 23, 864, 35), fill=C["gold"], width=2)
    d.line((864, 23, 852, 35), fill=C["gold"], width=2)

    # left panel
    box(d, (24, 78, 236, 568), fill=C["panel"], outline=C["border_soft"])
    text(d, (36, 88), loc["list_header"], size=10, bold=True, fill=C["gold"])
    names = [loc["general"]] + loc["tabs"]
    if loc is ZH:
        summaries = ["27 类消息 · 2 个频道", "10 类消息 · 0 个频道", "8 类消息 · 0 个频道", "15 类消息 · 0 个频道"]
    else:
        summaries = ["27 message types · 2 channels", "10 message types · 0 channels", "8 message types · 0 channels", "15 message types · 0 channels"]
    selected_idx = 0 if state == "initial" else 1
    for i, name in enumerate(names):
        x0, y0 = 36, 112 + i * 44
        selected = i == selected_idx
        fill = C["row_selected"] if selected else (C["row_hover"] if state == "hover" and i == 0 else C["row"])
        outline = C["gold_line"] if selected else C["border_soft"]
        box(d, (x0, y0, x0 + 188, y0 + 40), fill=fill, outline=outline)
        if selected:
            d.rectangle((x0, y0 + 1, x0 + 2, y0 + 39), fill=C["gold"])
        text(d, (x0 + 10, y0 + 4), name, size=11 if loc is EN else 12, bold=selected, fill=C["gold"] if selected else C["text"])
        text(d, (x0 + 10, y0 + 22), summaries[i], size=9 if loc is EN else 10, fill=C["muted"] if selected else C["dim"])
    button(d, (34, 534, 226, 558), loc["add"], size=10)

    # right panel
    box(d, (250, 78, 876, 568), fill=C["panel"], outline=C["border_soft"])
    selected_is_general = state == "initial"
    text(d, (266, 86), loc["editor_general"] if selected_is_general else loc["editor_tab"], size=13, bold=True, fill=C["text"])
    if selected_is_general:
        draw_text_block(d, 266, 114, loc["general_note"], 590, size=10, fill=C["muted"], line_h=16)
        cols_top = 150
    else:
        text(d, (266, 113), loc["name_label"], size=9, bold=True, fill=C["gold"])
        box(d, (266, 133, 626, 159), fill=C["panel_alt"], outline=C["border_soft"], radius=2)
        text(d, (276, 138), loc["tabs"][0], size=12, fill=C["text"])
        # small editor buttons
        bx = 876
        button(d, (bx - 172 - 58, 87, bx - 172, 109), loc["up"], disabled=True, size=9)
        button(d, (bx - 106 - 58, 87, bx - 106, 109), loc["down"], size=9)
        button(d, (bx - 12 - 86, 87, bx - 12, 109), loc["delete"], size=9)
        draw_text_block(d, 644, 113, loc["name_hint"], 216, size=9, fill=C["dim"], line_h=14)
        cols_top = 178
    scroll_top = cols_top + 40

    text(d, (266, cols_top), loc["msg_header"], size=10, bold=True, fill=C["gold"])
    text(d, (266, cols_top + 18), loc["msg_hint"], size=9, fill=C["dim"])
    text(d, (600, cols_top), loc["chan_header"], size=10, bold=True, fill=C["gold"])
    text(d, (600, cols_top + 18), loc["chan_hint"], size=9, fill=C["dim"])
    # scroll frames
    box(d, (266, scroll_top, 586, scroll_top + 366), fill=(13, 16, 21), outline=C["border_soft"])
    box(d, (600, scroll_top, 860, scroll_top + 366), fill=(13, 16, 21), outline=C["border_soft"])
    # subtle scrollbar tracks
    d.rounded_rectangle((579, scroll_top + 2, 583, scroll_top + 364), radius=2, fill=(20, 24, 31))
    d.rounded_rectangle((579, scroll_top + 2, 583, scroll_top + 310), radius=2, fill=(62, 68, 80))
    d.rounded_rectangle((853, scroll_top + 2, 857, scroll_top + 364), radius=2, fill=(20, 24, 31))

    if selected_is_general:
        checked_msgs = {"SAY", "YELL", "EMOTE", "WHISPER", "BN_WHISPER", "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER", "GUILD", "OFFICER", "GUILD_DISCORD", "GUILD_ACHIEVEMENT", "ACHIEVEMENT"}
        checked_chans = {loc["channels"][0], loc["channels"][1]}
    else:
        checked_msgs = {"WHISPER", "BN_WHISPER"}
        checked_chans = set()
    msg_keys = ["SAY", "YELL", "EMOTE", "WHISPER", "BN_WHISPER", "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT", "INSTANCE_CHAT_LEADER", "GUILD", "OFFICER", "GUILD_DISCORD", "GUILD_ACHIEVEMENT", "ACHIEVEMENT", "COMMUNITIES_CHANNEL"]
    for i, label in enumerate(loc["msg_labels"]):
        y = scroll_top + 5 + i * 20
        checkbox(d, 273, y, msg_keys[i] in checked_msgs)
        text(d, (296, y - 2), label, size=10, fill=C["text"])
    for i, channel in enumerate(loc["channels"]):
        y = scroll_top + 5 + i * 20
        checkbox(d, 607, y, channel in checked_chans)
        text(d, (630, y - 2), channel, size=10, fill=C["text"])

    # footer row 1
    hover_read = state == "hover"
    button(d, (24, 578, 186, 604), loc["read_all"], hover=hover_read, pressed=(state == "pressed"), size=10.5 if loc is EN else 11)
    button(d, (194, 578, 374, 604), loc["read_selected"], size=10.5 if loc is EN else 11)
    button(d, (382, 578, 494, 604), loc["save"], size=10.5 if loc is EN else 11)
    button(d, (502, 578, 598, 604), loc["discard"], size=10.5 if loc is EN else 11)
    button(d, (792, 578, 876, 604), loc["close"], size=11)

    # footer row 2
    text(d, (24, 613), loc["apply_group"], size=10, bold=True, fill=C["gold"])
    for i, label in enumerate(loc["apply_buttons"]):
        x = 138 + i * 186
        disabled = selected_is_general and i >= 2
        button(d, (x, 610, x + 178, 636), label, disabled=disabled, size=9 if loc is EN else 10)

    # status
    status_color = C["green"] if state == "initial" else C["gold"]
    status = loc["status_initial"] if state == "initial" else loc["status_read"]
    lines = wrap(status, font(10.5 if loc is EN else 11), 852)
    sy = 670 - len(lines) * 16 + 1
    for line in lines:
        text(d, (24, sy), line, size=10.5 if loc is EN else 11, fill=status_color)
        sy += 16

    # caption strip (clear that this is a rendered preview)
    d.rectangle((0, 682, 899, 699), fill=(5, 7, 10))
    text(d, (450, 691), loc["automode_caption"], size=9, fill=C["muted"], anchor="mm")

    if cursor_pos:
        cursor(d, cursor_pos[0], cursor_pos[1], pressed=pressed)
    return im


def game_backdrop(loc):
    """Abstract dark game-chat backdrop used behind the login dialog."""
    im = Image.new("RGB", (900, 700), (13, 19, 27))
    d = ImageDraw.Draw(im)
    # vertical colour wash (no game art)
    for y in range(700):
        t = y / 699
        r = int(15 + 11 * t)
        g = int(22 + 3 * t)
        b = int(30 - 4 * t)
        d.line((0, y, 899, y), fill=(r, g, b))
    # soft diagonals
    d.polygon([(0, 430), (360, 190), (520, 0), (690, 0), (260, 430), (0, 610)], fill=(18, 27, 37))
    d.polygon([(590, 700), (900, 480), (900, 700)], fill=(28, 23, 23))
    # faux game chat frame at lower left
    d.rounded_rectangle((62, 412, 438, 650), radius=7, fill=(7, 16, 23), outline=(35, 45, 56), width=1)
    for i, line in enumerate([
        "[2. 本地防务]  [玩家甲]: 有人一起打本吗？",
        "[公会] [玩家乙]: 今晚八点活动，提前进组。",
        "[团队] [玩家丙]: 集合石已开，缺治疗。",
        "[密语] [玩家丁] → 你: 好的，稍后见。",
    ]):
        text(d, (80, 438 + i * 29), line, size=10, fill=(112, 148, 148) if i == 0 else (132, 161, 123))
    # faux chat tabs
    for i, name in enumerate([loc["general"]] + loc["tabs"]):
        x = 62 + i * 79
        fill = (34, 41, 52) if i != 0 else (57, 49, 32)
        outline = C["gold_dim"] if i == 0 else (46, 54, 68)
        d.rounded_rectangle((x, 381, x + 74, 407), radius=4, fill=fill, outline=outline, width=1)
        text(d, (x + 37, 394), name, size=9, fill=C["gold"] if i == 0 else C["muted"], anchor="mm")
    # brand watermark top-left
    logo = Image.open(ROOT / "assets" / "logo.png").convert("RGBA").resize((54, 54), Image.LANCZOS)
    im.paste(logo, (30, 26), logo)
    text(d, (98, 32), "ChatTabPresets", size=17, bold=True, fill=C["gold"])
    text(d, (99, 56), "聊天标签预设 · 演示预览（按真实界面绘制）" if loc is ZH else "chat tab presets · rendered UI preview", size=9, fill=C["muted"])
    return im


def mention_prefix(draw, x, y, size=11):
    text(draw, (x, y), "ChatTabPresets", size=size, bold=True, fill=C["gold"])
    return x + font(size, True).getlength("ChatTabPresets") + 7


def dialog_body_layout(loc, width=592):
    f = font(11)
    lines = []
    for raw in loc["login_body"].split("\n"):
        if raw == "":
            lines.append("")
        else:
            lines.extend(wrap(raw, f, width))
    return lines


def draw_login_dialog(draw, loc, *, hover_idx=None, pressed_idx=None):
    lines = dialog_body_layout(loc)
    line_h = 17
    body_h = len(lines) * line_h
    w = 640
    h = max(480, 56 + body_h + 82)
    x = (900 - w) // 2
    y = max(24, (700 - h) // 2 - 6)
    box(draw, (x, y, x + w, y + h), fill=C["bg"], outline=C["gold_line"], width=1, radius=0)
    draw.rectangle((x, y, x + w, y + 1), fill=C["border_gold"])
    text(draw, (x + 24, y + 18), loc["login_title"], size=18, bold=True, fill=C["gold"])
    draw.line((x + w - 36, y + 20, x + w - 24, y + 32), fill=C["gold"], width=2)
    draw.line((x + w - 24, y + 20, x + w - 36, y + 32), fill=C["gold"], width=2)
    ty = y + 58
    for line in lines:
        if line:
            text(draw, (x + 24, ty), line, size=11, fill=C["text"])
        ty += line_h
    by = y + h - 22 - 26
    bw, bh = 140, 26
    skip_x = x + w - 24 - bw
    apply_x = skip_x - 8 - bw
    button(draw, (apply_x, by, apply_x + bw, by + bh), loc["btn_apply"], primary=True, hover=(hover_idx == 0), pressed=(pressed_idx == 0), size=11)
    button(draw, (skip_x, by, skip_x + bw, by + bh), loc["btn_skip"], hover=(hover_idx == 1), pressed=(pressed_idx == 1), size=11)
    return {"x": x, "y": y, "w": w, "h": h, "apply": (apply_x, by, bw, bh), "skip": (skip_x, by, bw, bh)}


def draw_login_frame(loc, stage, cursor_pos=None, hover_idx=None, pressed_idx=None):
    bg = game_backdrop(loc)
    if stage in ("dialog", "hover", "click"):
        overlay = Image.new("RGBA", bg.size, (0, 0, 0, 150))
        bg = Image.alpha_composite(bg.convert("RGBA"), overlay).convert("RGB")
        d = ImageDraw.Draw(bg)
        geo = draw_login_dialog(d, loc, hover_idx=hover_idx, pressed_idx=pressed_idx)
        caption = loc["login_cap_1"] if stage != "click" else loc["login_cap_2"]
        text(d, (450, 676), caption, size=10.5, bold=True, fill=C["gold"], anchor="mm")
        if cursor_pos:
            cursor(d, cursor_pos[0], cursor_pos[1], pressed=(stage == "click"))
        return bg

    # after the choice: show the chat messages as a clean illustrative panel
    d = ImageDraw.Draw(bg)
    x0, y0, x1, y1 = 70, 190, 830, 520
    d.rounded_rectangle((x0, y0, x1, y1), radius=10, fill=(8, 12, 18), outline=C["gold_line"], width=1)
    d.rectangle((x0 + 1, y0 + 1, x1 - 1, y0 + 2), fill=C["border_gold"])
    header = loc["chat_header_after"] if stage == "after_decline" else loc["chat_header_next"]
    text(d, (x0 + 24, y0 + 16), header, size=12, bold=True, fill=C["gold"])
    d.line((x0 + 24, y0 + 42, x1 - 24, y0 + 42), fill=C["border_soft"])
    messages = [loc["chat_hint"]] if "chat_hint" in loc else [loc["login_hint"]]
    if stage == "after_decline":
        messages.append(loc["chat_skipped"])
    else:
        messages.append(loc["mismatch_declined"])
    my = y0 + 64
    for msg in messages:
        px = x0 + 24
        y = my
        # first line with prefix; continuation lines indented
        f = font(11)
        first = True
        for raw in wrap(msg, f, x1 - x0 - 48 - 100):
            if first:
                mention_prefix(d, px, y, size=11)
                text(d, (px + 108, y), raw, size=11, fill=(240, 237, 230))
                first = False
            else:
                text(d, (px + 108, y), raw, size=11, fill=(240, 237, 230))
            y += 19
        my = y + 15
    caption = loc["login_cap_2"] if stage == "after_decline" else loc["login_cap_3"]
    text(d, (450, 676), caption, size=10.5, bold=True, fill=C["gold"], anchor="mm")
    if stage == "next_login":
        # no popup badge
        badge = "不再弹窗 · 仅聊天提示" if loc is ZH else "NO POPUP · CHAT HINT ONLY"
        bw = 200 if loc is ZH else 260
        d.rounded_rectangle((x1 - bw - 22, y0 + 12, x1 - 22, y0 + 36), radius=8, fill=(29, 56, 39), outline=(100, 179, 120), width=1)
        text(d, (x1 - 22 - bw / 2, y0 + 24), badge, size=9, bold=True, fill=C["green"], anchor="mm")
    if cursor_pos:
        cursor(d, cursor_pos[0], cursor_pos[1])
    return bg


def save_gif(frames, durations, stem, poster=False):
    path = OUT / f"{stem}.gif"
    # Global palette conversion gives stable colours between frames.
    base = frames[0].quantize(colors=256, method=Image.Quantize.MEDIANCUT)
    pal_frames = [base] + [f.quantize(palette=base, dither=Image.Dither.NONE) for f in frames[1:]]
    pal_frames[0].save(path, save_all=True, append_images=pal_frames[1:], duration=durations, loop=0, optimize=True, disposal=2)
    if poster:
        frames[0].save(OUT / f"{stem}.png", optimize=True)
    return path


def build_main(loc, suffix):
    frames, durations = [], []
    # initial: General selected, cursor idles at lower right of editor
    frames.append(draw_main_frame(loc, "initial", cursor_pos=(752, 548)))
    durations.append(1800)
    # hover over Read all tabs
    frames.append(draw_main_frame(loc, "hover", cursor_pos=(92, 587)))
    durations.append(900)
    # pressed state
    frames.append(draw_main_frame(loc, "pressed", cursor_pos=(92, 588), pressed=True))
    durations.append(220)
    # result: read-all selects the first refreshed preset; cursor still near button
    frames.append(draw_main_frame(loc, "result", cursor_pos=(132, 594)))
    durations.append(1700)
    # settle: cursor leaves buttons
    frames.append(draw_main_frame(loc, "result", cursor_pos=(752, 546)))
    durations.append(2200)
    p = save_gif(frames, durations, f"demo-config-readall.{suffix}", poster=True)
    print(p.name, p.stat().st_size, "bytes")


def build_login(loc, suffix):
    # Geometry with no hover, to aim the pointer.
    probe = Image.new("RGB", (900, 700), (0, 0, 0))
    geo = draw_login_dialog(ImageDraw.Draw(probe), loc)
    skip_x, skip_y, bw, bh = geo["skip"]
    apply_x, apply_y, abw, abh = geo["apply"]
    frames = []
    durations = []
    # dialog appears, cursor away from buttons
    frames.append(draw_login_frame(loc, "dialog", cursor_pos=(632, 470)))
    durations.append(1900)
    # hover "Don't apply"
    frames.append(draw_login_frame(loc, "hover", cursor_pos=(skip_x + 64, skip_y + 8), hover_idx=1))
    durations.append(1000)
    # click
    frames.append(draw_login_frame(loc, "click", cursor_pos=(skip_x + 64, skip_y + 9), hover_idx=1, pressed_idx=1))
    durations.append(260)
    # immediately after: chat confirmation, cursor fades away
    frames.append(draw_login_frame(loc, "after_decline"))
    durations.append(2900)
    # next login: no popup, only chat hints
    frames.append(draw_login_frame(loc, "next_login"))
    durations.append(3200)
    p = save_gif(frames, durations, f"demo-login-optout.{suffix}", poster=True)
    print(p.name, p.stat().st_size, "bytes")


if __name__ == "__main__":
    build_main(ZH, "zh")
    build_main(EN, "en")
    build_login(ZH, "zh")
    build_login(EN, "en")
