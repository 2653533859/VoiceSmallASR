#!/usr/bin/env python3
"""生成符合 macOS 现代设计规范的 VoiceSmallASR 软件图标。

元素理念：
- 黑色/钛金深邃磨砂圆角矩形（macOS 标准 Squircle，对齐 Vimpo 暗黑质感）；
- 核心标识：金色与暖琥珀渐变融合的「声波音频条 + 晶体播放键 + 双语字幕条」；
- 底部柔和投射阴影与顶部极细物理反光边缘。
"""

import os

from PIL import Image, ImageDraw, ImageFilter

TARGET_DIR = "app/macos/Runner/Assets.xcassets/AppIcon.appiconset"


def generate_icon_1024():
    W, H = 1024, 1024
    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))

    pad = 100
    size = 824
    r = 185

    # 1. 物理环境投影 (Shadow)
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow)
    sdraw.rounded_rectangle(
        [pad + 8, pad + 24, pad + size - 8, pad + size + 24],
        radius=r,
        fill=(0, 0, 0, 160),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(22))
    canvas.alpha_composite(shadow)

    # 2. 主体圆角矩形容器 (Squircle with radial/linear dark gradient)
    squircle = Image.new("RGBA", (size, size))
    for y in range(size):
        t = y / size
        # 顶部深灰褐色 #2B241F -> 底部墨炭黑 #13100E
        r_val = int(43 * (1 - t) + 18 * t)
        g_val = int(36 * (1 - t) + 15 * t)
        b_val = int(30 * (1 - t) + 13 * t)
        for x in range(size):
            squircle.putpixel((x, y), (r_val, g_val, b_val, 255))

    mask = Image.new("L", (size, size), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.rounded_rectangle([0, 0, size, size], radius=r, fill=255)

    base_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    base_layer.paste(squircle, (pad, pad), mask)
    canvas.alpha_composite(base_layer)

    # 3. 顶部边缘玻璃微光描边 (Specular Edge Rim)
    rim_img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim_img)
    rdraw.rounded_rectangle(
        [1, 1, size - 2, size - 2],
        radius=r,
        outline=(255, 255, 255, 45),
        width=2,
    )
    rim_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    rim_layer.paste(rim_img, (pad, pad), mask)
    canvas.alpha_composite(rim_layer)

    # 4. 声学同心波纹底纹 (Subtle Acoustic Waves)
    cx, cy = W // 2, H // 2 - 16
    wave_img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    wdraw = ImageDraw.Draw(wave_img)
    for radius in [120, 190, 260, 330]:
        wdraw.ellipse(
            [cx - radius, cy - radius, cx + radius, cy + radius],
            outline=(245, 158, 11, 22),
            width=2,
        )
    canvas.alpha_composite(wave_img)

    # 5. 核心图腾背后琥珀微光 (Ambient Glow)
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(glow)
    gdraw.ellipse(
        [cx - 160, cy - 140, cx + 160, cy + 140],
        fill=(217, 119, 6, 85),
    )
    glow = glow.filter(ImageFilter.GaussianBlur(38))
    canvas.alpha_composite(glow)

    # 6. 声波均衡条 + 播放按钮复合图腾
    glyph_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    gldraw = ImageDraw.Draw(glyph_layer)

    # 左侧 3 条阶梯声波
    bars = [
        (cx - 200, 130),
        (cx - 145, 240),
        (cx - 90, 340),
    ]
    for bx, bh in bars:
        by0 = cy - bh // 2 - 10
        by1 = cy + bh // 2 - 10
        gldraw.rounded_rectangle(
            [bx - 14, by0, bx + 14, by1],
            radius=14,
            fill=(245, 158, 11, 255),
        )

    # 居中圆角播放三角徽标 (Play Triangle)
    # 采用微调顶点的饱满三角
    pts = [
        (cx - 10, cy - 150 - 10),
        (cx + 200, cy - 10),
        (cx - 10, cy + 150 - 10),
    ]
    gldraw.polygon(pts, fill=(251, 191, 36, 255))

    # 三角形三个角的平滑圆化处理
    corner_r = 20
    gldraw.ellipse(
        [pts[0][0] - corner_r, pts[0][1] - corner_r, pts[0][0] + corner_r, pts[0][1] + corner_r],
        fill=(251, 191, 36, 255),
    )
    gldraw.ellipse(
        [pts[1][0] - corner_r, pts[1][1] - corner_r, pts[1][0] + corner_r, pts[1][1] + corner_r],
        fill=(251, 191, 36, 255),
    )
    gldraw.ellipse(
        [pts[2][0] - corner_r, pts[2][1] - corner_r, pts[2][0] + corner_r, pts[2][1] + corner_r],
        fill=(251, 191, 36, 255),
    )

    # 右侧 2 条声波扩散波
    right_bars = [
        (cx + 250, 200),
        (cx + 295, 110),
    ]
    for rx, rh in right_bars:
        ry0 = cy - rh // 2 - 10
        ry1 = cy + rh // 2 - 10
        gldraw.rounded_rectangle(
            [rx - 12, ry0, rx + 12, ry1],
            radius=12,
            fill=(217, 119, 6, 240),
        )

    # 底部双语字幕示意条 (Bilingual Subtitle Pill Bands)
    sub_y = cy + 195
    # 原文条
    gldraw.rounded_rectangle(
        [cx - 160, sub_y, cx - 15, sub_y + 22],
        radius=11,
        fill=(254, 243, 199, 250),
    )
    # 译文条 (琥珀金)
    gldraw.rounded_rectangle(
        [cx + 15, sub_y, cx + 160, sub_y + 22],
        radius=11,
        fill=(245, 158, 11, 250),
    )

    canvas.alpha_composite(glyph_layer)
    return canvas


def main():
    os.makedirs(TARGET_DIR, exist_ok=True)
    master = generate_icon_1024()

    sizes = [
        ("app_icon_1024.png", 1024),
        ("app_icon_512.png", 512),
        ("app_icon_256.png", 256),
        ("app_icon_128.png", 128),
        ("app_icon_64.png", 64),
        ("app_icon_32.png", 32),
        ("app_icon_16.png", 16),
    ]

    for filename, px in sizes:
        resized = master.resize((px, px), Image.Resampling.LANCZOS)
        path = os.path.join(TARGET_DIR, filename)
        resized.save(path, "PNG", optimize=True)
        print(f"Generated: {path} ({px}x{px})")


if __name__ == "__main__":
    main()
