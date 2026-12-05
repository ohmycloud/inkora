// SPDX-License-Identifier: GPL-3.0-only
// Palette data adapted from rime/squirrel 5304e300cf5c57eb25b0541440aaf3c9921168b6.
// Authors and original ABGR values: resources/themes/squirrel-presets.json.
// Modifications: normalized to sRGB RGBA, resolved missing label/comment colors.
// See resources/themes/NOTICE.txt and third_party/licenses/squirrel-GPL-3.0.txt.
pub const Row = struct {
    background: u32,
    preedit: u32,
    text: u32,
    comment: u32,
    label: u32,
    selected_background: u32,
    selected_text: u32,
    selected_comment: u32,
    selected_label: u32,
    border: u32,
};
pub const rows = [_]Row{
    // aqua
    .{
        .background = 0xeeeeecee,
        .preedit = 0x606060ff,
        .text = 0x000000ff,
        .comment = 0x5a5a5aff,
        .label = 0x4f4f4fff,
        .selected_background = 0x0a3afaee,
        .selected_text = 0xffffffff,
        .selected_comment = 0x9dacfcff,
        .selected_label = 0xadbdfdff,
        .border = 0x00000000,
    },
    // azure
    .{
        .background = 0x014e8bee,
        .preedit = 0x77a6cfff,
        .text = 0xcceaffff,
        .comment = 0x6496c6ff,
        .label = 0x88b6d8ff,
        .selected_background = 0x00000000,
        .selected_text = 0xfffe7fff,
        .selected_comment = 0xfffe7fff,
        .selected_label = 0xaaa955ff,
        .border = 0x00000000,
    },
    // luna
    .{
        .background = 0x000000dd,
        .preedit = 0xa5a5a5ff,
        .text = 0xeeeeecff,
        .comment = 0xa5a5a5ff,
        .label = 0x9f9f9dff,
        .selected_background = 0x00000040,
        .selected_text = 0xffff7fff,
        .selected_comment = 0x9d9c44ff,
        .selected_label = 0xaaaa55ff,
        .border = 0x00000000,
    },
    // ink
    .{
        .background = 0xffffffee,
        .preedit = 0x5a5a5aff,
        .text = 0x000000ff,
        .comment = 0x5a5a5aff,
        .label = 0x555555ff,
        .selected_background = 0x000000cc,
        .selected_text = 0xffffffff,
        .selected_comment = 0x808080ff,
        .selected_label = 0xaaaaaaff,
        .border = 0x00000000,
    },
    // apathy
    .{
        .background = 0xffffffff,
        .preedit = 0x424242ff,
        .text = 0x424242ff,
        .comment = 0x999999ff,
        .label = 0x818181ff,
        .selected_background = 0xe4f0ffff,
        .selected_text = 0x006eeeff,
        .selected_comment = 0x006eeeff,
        .selected_label = 0x4c99f4ff,
        .border = 0x00000000,
    },
    // mojave_dark
    .{
        .background = 0x202325ff,
        .preedit = 0xdddddeff,
        .text = 0xdddddeff,
        .comment = 0xdddddeff,
        .label = 0x858788ff,
        .selected_background = 0x005dcbff,
        .selected_text = 0xffffffff,
        .selected_comment = 0xffffffff,
        .selected_label = 0xffffffff,
        .border = 0x020202ff,
    },
    // solarized_light
    .{
        .background = 0xfcf6e3f0,
        .preedit = 0x92a0a1ff,
        .text = 0x006059ff,
        .comment = 0x425a00ff,
        .label = 0x0066a8ff,
        .selected_background = 0xeee8d5ff,
        .selected_text = 0xdc322fff,
        .selected_comment = 0xd23683ff,
        .selected_label = 0xd55f00ff,
        .border = 0xffffebff,
    },
    // solarized_dark
    .{
        .background = 0x0a2a35f0,
        .preedit = 0x5d6e75ff,
        .text = 0xff8973ff,
        .comment = 0xff8ac3ff,
        .label = 0xf48d47ff,
        .selected_background = 0x163540ff,
        .selected_text = 0x529f98ff,
        .selected_comment = 0x899928ff,
        .selected_label = 0x4789ccff,
        .border = 0x001f2aff,
    },
};
