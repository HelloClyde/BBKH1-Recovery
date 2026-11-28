#include "h1_sdk.h"
#include "font_glyphs.h"

#define PET_HIGH_PRESET 2100000000
#define PET_ALL_NINES_PRESET 999999999
#define PET_MAX_RECORDS 1000u
#define PET_RECORD_BYTES 28u
#define PET_HEADER_BYTES 8u
#define PET_MAX_SAVE (PET_HEADER_BYTES + PET_RECORD_BYTES * PET_MAX_RECORDS + 1u)

#define PET_FOLDER "A:\\系统\\数据\\"
static const char wallet_path[] = PET_FOLDER "SysPet.yzj";
static const char pending_path[] = PET_FOLDER "H1PETNEW.TMP";
static const char previous_path[] = PET_FOLDER "H1PETOLD.BAK";

static void *gui;
static void *fs;
static volatile h1_u32 *pet_data;
static h1_u8 image[PET_MAX_SAVE] __attribute__((section(".h1_noinit.wallet")));
static h1_u16 pixels[480 * 272] __attribute__((section(".h1_noinit.pixels")));

static const char *notice;
static h1_s32 undo_amount;
static int can_undo;
static int selected;

static int compatible(void)
{
    gui = h1_runtime_table(H1_RUNTIME_GUI_TABLE_SLOT);
    fs = h1_runtime_table(H1_RUNTIME_FS_TABLE_SLOT);
    if (gui != (void *)0x802aa110u || fs != (void *)0x802aa080u)
        return 0;
    return h1_runtime_entry(gui, 0xa98) == (void *)0x800454b0u &&
           h1_runtime_entry(gui, 0xa9c) == (void *)0x800454dcu &&
           h1_runtime_entry(gui, 0x884) == (void *)0x8006734cu &&
           h1_runtime_entry(fs, 0x28) == (void *)0x8004e1e0u;
}

static int read_live(void)
{
    h1_u32 address = *(volatile const h1_u32 *)0x8058ff60u;
    if (address < 0x80004000u || address > 0x83c00000u - PET_MAX_SAVE ||
        (address & 3u))
        return 0;
    pet_data = (volatile h1_u32 *)address;
    return pet_data[1] <= PET_MAX_RECORDS;
}

static int file_exists(const char *path)
{
    h1_file *file = h1_fopen(path, "rb");
    if (!file)
        return 0;
    h1_fclose(file);
    return 1;
}

static int rename_file(const char *from, const char *to)
{
    typedef int (*Rename)(const char *, const char *);
    return ((Rename)h1_runtime_entry(fs, 0x28))(from, to);
}

static void put_word(h1_u8 *p, h1_u32 value)
{
    for (unsigned i = 0; i < 4; ++i)
        p[i] = (h1_u8)(value >> (i * 8u));
}

static h1_u32 get_word(const h1_u8 *p)
{
    return (h1_u32)p[0] | (h1_u32)p[1] << 8 |
           (h1_u32)p[2] << 16 | (h1_u32)p[3] << 24;
}

static h1_u8 header_sum(const h1_u8 *bytes)
{
    unsigned sum = 0;
    for (unsigned i = 0; i < PET_HEADER_BYTES; ++i)
        sum += bytes[i];
    return (h1_u8)sum;
}

/* Firmware V1.41 requires at least one 28-byte record on disk. This record
   identifies the tool and carries zero minutes, with the device's current time. */
static void initial_record(h1_u8 *record)
{
    typedef void (*ReadClock)(h1_u16 *);
    static const char name[] = "金币工具";
    h1_u16 clock[8];
    ((ReadClock)h1_runtime_entry(gui, 0x884))(clock);
    for (unsigned i = 0; i < PET_RECORD_BYTES; ++i)
        record[i] = 0;
    for (unsigned i = 0; i + 1 < sizeof(name); ++i)
        record[i] = (h1_u8)name[i];
    record[20] = record[24] = (h1_u8)(clock[4] + 1u);
    record[21] = record[25] = (h1_u8)clock[2];
    record[22] = record[26] = (h1_u8)clock[3];
    record[23] = record[27] = (h1_u8)clock[1];
}

/* A readable stock file may also be the 9-byte empty form. */
static int read_header(h1_file *file, h1_u8 *header, unsigned *size)
{
    if (h1_fread(header, 1, PET_HEADER_BYTES, file) != PET_HEADER_BYTES)
        return 0;
    h1_u32 records = ~get_word(header + 4);
    if (records > PET_MAX_RECORDS)
        return 0;
    *size = PET_HEADER_BYTES + records * PET_RECORD_BYTES + 1u;
    return h1_fseek(file, 0, H1_SEEK_END) == (int)*size;
}

static int read_saved_amount(h1_s32 *amount)
{
    h1_file *file = h1_fopen(wallet_path, "rb");
    if (!file)
        return 0;
    h1_u8 header[PET_HEADER_BYTES];
    unsigned size;
    h1_u8 sum;
    int valid = read_header(file, header, &size) &&
                h1_fseek(file, (int)size - 1, H1_SEEK_SET) == (int)size - 1 &&
                h1_fread(&sum, 1, 1, file) == 1 && sum == header_sum(header);
    int closed = h1_fclose(file);
    if (!valid || closed)
        return -1;
    if (size == PET_HEADER_BYTES + 1u)
        return 0;
    *amount = (h1_s32)~get_word(header);
    return 1;
}

static int matches_image(const char *path, unsigned size)
{
    h1_file *file = h1_fopen(path, "rb");
    if (!file)
        return 0;
    h1_u8 chunk[128];
    int matches = h1_fseek(file, 0, H1_SEEK_END) == (int)size &&
                  h1_fseek(file, 0, H1_SEEK_SET) == 0;
    for (unsigned offset = 0; matches && offset < size; offset += sizeof(chunk)) {
        unsigned len = size - offset;
        if (len > sizeof(chunk))
            len = sizeof(chunk);
        if (h1_fread(chunk, 1, len, file) != len) {
            matches = 0;
            break;
        }
        for (unsigned i = 0; i < len; ++i) {
            if (chunk[i] != image[offset + i]) {
                matches = 0;
                break;
            }
        }
    }
    int closed = h1_fclose(file);
    return matches && !closed;
}

static unsigned make_image(h1_s32 amount)
{
    unsigned records = pet_data[1];
    const volatile h1_u8 *source = (const volatile h1_u8 *)(pet_data + 2);
    for (unsigned i = 0; i < records * PET_RECORD_BYTES; ++i)
        image[PET_HEADER_BYTES + i] = source[i];
    if (!records) {
        initial_record(image + PET_HEADER_BYTES);
        records = 1;
    }
    put_word(image, ~(h1_u32)amount);
    put_word(image + 4, ~records);
    unsigned end = PET_HEADER_BYTES + records * PET_RECORD_BYTES;
    image[end] = header_sum(image);
    return end + 1u;
}

static void apply_image(void)
{
    unsigned records = ~get_word(image + 4);
    volatile h1_u8 *destination = (volatile h1_u8 *)(pet_data + 2);
    for (unsigned i = 0; i < records * PET_RECORD_BYTES; ++i)
        destination[i] = image[PET_HEADER_BYTES + i];
    pet_data[1] = records;
    pet_data[0] = ~get_word(image);
}

static int save_amount(h1_s32 amount)
{
    unsigned size = make_image(amount);
    if (matches_image(wallet_path, size))
        return 1;

    h1_file *file = h1_fopen(pending_path, "wb");
    if (!file)
        return 0;
    h1_size_t wrote = h1_fwrite(image, 1, size, file);
    int closed = h1_fclose(file);
    if (wrote != size || closed || !matches_image(pending_path, size))
        return 0;

    int moved = file_exists(wallet_path);
    if (moved) {
        if (file_exists(previous_path) && h1_remove(previous_path))
            return 0;
        if (rename_file(wallet_path, previous_path))
            return 0;
    }

    if (rename_file(pending_path, wallet_path) || !matches_image(wallet_path, size)) {
        if (moved && !file_exists(wallet_path))
            rename_file(previous_path, wallet_path);
        return 0;
    }
    return 1;
}

/* If power failed during the rename, recover the previous verified stock file
   on opening this tool, provided the live wallet still has its boot defaults. */
static int recover_interrupted_save(void)
{
    if (pet_data[0] != 100u || pet_data[1] != 0u || file_exists(wallet_path))
        return 0;
    h1_file *file = h1_fopen(previous_path, "rb");
    if (!file)
        return 0;
    unsigned size;
    int valid = read_header(file, image, &size) && size > PET_HEADER_BYTES + 1u &&
                h1_fseek(file, 0, H1_SEEK_SET) == 0 &&
                h1_fread(image, 1, size, file) == size &&
                image[size - 1] == header_sum(image);
    int closed = h1_fclose(file);
    if (!valid || closed || rename_file(previous_path, wallet_path) ||
        !matches_image(wallet_path, size))
        return 0;
    apply_image();
    return 1;
}

enum Action { HIGH_PRESET, ALL_NINES_PRESET, UNDO, SAVE_ONLY, EXIT };
struct Button {
    int x, y, w, h;
    const char *label;
};

static const struct Button buttons[] = {
    {20, 152, 215, 40, "设为 21 亿"},
    {245, 152, 215, 40, "设为 999,999,999"},
    {20, 201, 215, 40, "撤销上次"},
    {245, 201, 215, 40, "保存当前"},
    {394, 12, 66, 30, "退出"},
};

#define RGB(r,g,b) ((h1_u16)(((r) >> 3) << 11 | ((g) >> 2) << 5 | ((b) >> 3)))
#define PAGE RGB(13, 22, 33)
#define PANEL RGB(23, 37, 51)
#define CONTROL RGB(31, 49, 66)
#define INACTIVE RGB(23, 34, 45)
#define LINE RGB(66, 89, 104)
#define COIN RGB(255, 203, 104)
#define INK RGB(240, 246, 252)
#define MUTED RGB(171, 192, 209)

static void rect(int x, int y, int w, int h, h1_u16 color)
{
    for (int dy = 0; dy < h; ++dy)
        for (int dx = 0; dx < w; ++dx)
            pixels[(y + dy) * 480 + x + dx] = color;
}

static void text(int x, int y, const char *label, h1_u16 color, int scale)
{
    const h1_u8 *next = (const h1_u8 *)label;
    while (*next) {
        unsigned code = *next++;
        if (code & 0x80)
            code = (code << 8) | *next++;
        for (unsigned i = 0; i < sizeof(glyphs) / sizeof(glyphs[0]); ++i) {
            const struct Glyph *glyph = &glyphs[i];
            if (glyph->code != code)
                continue;
            for (unsigned dy = 0; dy < 16; ++dy)
                for (unsigned dx = 0; dx < glyph->width; ++dx)
                    if (glyph->rows[dy] & (0x8000u >> dx))
                        rect(x + (int)dx * scale, y + (int)dy * scale,
                             scale, scale, color);
            x += (int)glyph->width * scale;
            break;
        }
    }
}

static void format_coins(h1_s32 value, char *output)
{
    unsigned n = (h1_u32)value;
    if (value < 0) {
        *output++ = '-';
        n = 0u - n;
    }

    char digits[10];
    unsigned used = 0;
    do {
        digits[used++] = (char)('0' + n % 10u);
        n /= 10u;
    } while (n);
    while (used) {
        *output++ = digits[--used];
        if (used && used % 3u == 0)
            *output++ = ',';
    }
    *output = 0;
}

static void large_balance(const char *digits)
{
    static const h1_u8 rows[][7] = {
        {14, 17, 17, 17, 17, 17, 14}, {4, 12, 4, 4, 4, 4, 14},
        {14, 17, 1, 2, 4, 8, 31}, {30, 1, 1, 14, 1, 1, 30},
        {2, 6, 10, 18, 31, 2, 2}, {31, 16, 16, 30, 1, 1, 30},
        {6, 8, 16, 30, 17, 17, 14}, {31, 1, 2, 4, 8, 8, 8},
        {14, 17, 17, 14, 17, 17, 14}, {14, 17, 17, 15, 1, 2, 12},
        {0, 0, 0, 31, 0, 0, 0}, {0, 0, 0, 0, 0, 4, 8},
    };
    int count = 0;
    while (digits[count])
        ++count;
    int scale = count > 7 ? 2 : 4;
    for (int i = 0; digits[i]; ++i) {
        unsigned glyph = digits[i] == '-' ? 10u :
                         digits[i] == ',' ? 11u : (unsigned)(digits[i] - '0');
        for (int y = 0; y < 7; ++y)
            for (int x = 0; x < 5; ++x)
                if (rows[glyph][y] & (1u << (4 - x)))
                    rect(36 + (i * 6 + x) * scale, 98 + y * scale,
                         scale, scale, COIN);
    }
}

static void paint(void)
{
    /* Ten digits, three separators, a sign and a terminator. */
    char live[15];
    char saved[15];
    h1_s32 saved_amount;
    int saved_state = pet_data ? read_saved_amount(&saved_amount) : 0;
    if (pet_data)
        format_coins((h1_s32)pet_data[0], live);
    if (saved_state == 1)
        format_coins(saved_amount, saved);

    rect(0, 0, 480, 272, PAGE);
    rect(20, 12, 4, 29, COIN);
    rect(20, 54, 440, 88, PANEL);
    rect(263, 69, 1, 57, LINE);
    if (pet_data)
        large_balance(live);
    for (int i = 0; i <= EXIT; ++i) {
        const struct Button *b = &buttons[i];
        int enabled = i == EXIT || (pet_data && (i != UNDO || can_undo));
        rect(b->x, b->y, b->w, b->h, enabled && i == selected ? COIN : LINE);
        rect(b->x + 1, b->y + 1, b->w - 2, b->h - 2,
             enabled ? CONTROL : INACTIVE);
        if (i == HIGH_PRESET)
            rect(b->x + 1, b->y + 1, 4, b->h - 2, COIN);
    }
    text(35, 15, "宠物金币工具", INK, 2);
    text(36, 70, "当前金币", MUTED, 1);
    if (!pet_data)
        text(36, 101, "--", INK, 1);
    text(280, 70, "磁盘金币", MUTED, 1);
    text(280, 101, saved_state == 1 ? saved :
                    saved_state == -1 ? "存档异常" : "暂无有效存档",
         INK, saved_state == 1 ? 2 : 1);
    for (int i = 0; i <= EXIT; ++i) {
        const struct Button *b = &buttons[i];
        int enabled = i == EXIT || (pet_data && (i != UNDO || can_undo));
        text(b->x + (i == EXIT ? 16 : 15), b->y + (i == EXIT ? 8 : 13),
             b->label, enabled ? INK : MUTED, 1);
    }
    text(20, 249, notice, MUTED, 1);
    h1_blit_rgb565(0, 0, 480, 272, pixels);
    h1_present_full_screen();
}

static void perform(enum Action action)
{
    if (!pet_data)
        return;
    h1_s32 old = (h1_s32)pet_data[0];
    h1_s32 next = old;
    switch (action) {
    case HIGH_PRESET:
        next = PET_HIGH_PRESET;
        break;
    case ALL_NINES_PRESET:
        next = PET_ALL_NINES_PRESET;
        break;
    case UNDO:
        if (!can_undo) {
            notice = "本次打开后暂无可撤销的修改";
            return;
        }
        next = undo_amount;
        break;
    case SAVE_ONLY:
    case EXIT:
        break;
    }
    if (!save_amount(next)) {
        notice = "写档失败，运行余额未改动";
        return;
    }
    apply_image();
    if (action == UNDO) {
        can_undo = 0;
        notice = "已撤销并保存";
    } else {
        if (old != next) {
            undo_amount = old;
            can_undo = 1;
        }
        notice = "已保存，可直接进入宠物商店";
    }
}

static int sample_touch(h1_u16 *x, h1_u16 *y)
{
    typedef void (*ReadTouch)(h1_u16 *, h1_u16 *);
    *x = *y = 65535;
    ((ReadTouch)h1_runtime_entry(gui, 0x6c0))(x, y);
    return *x < 480 && *y < 272;
}

static int touched(int x, int y)
{
    for (int i = 0; i <= EXIT; ++i) {
        const struct Button *b = &buttons[i];
        if (x >= b->x && x < b->x + b->w && y >= b->y && y < b->y + b->h)
            return i;
    }
    return -1;
}

static void app_loop(void)
{
    typedef void (*Delay)(unsigned);
    Delay delay = (Delay)h1_runtime_entry(
        h1_runtime_table(H1_RUNTIME_SYS_TABLE_SLOT), 0x080);
    h1_u16 x = 0, y = 0;
    int pen = 0, valid_touch = 0;
    int held = 0;
    selected = HIGH_PRESET;
    can_undo = 0;
    pet_data = 0;
    notice = "触屏选择，或用方向键和确认键";
    if (!read_live()) {
        pet_data = 0;
        notice = "无法读取宠物数据，请重启主机";
    } else if (recover_interrupted_save()) {
        notice = "已恢复上次保存的金币档";
    }
    paint();
    for (;;) {
        int event, value;
        int action = -1;
        int redraw = 0;
        h1_event_fetch(&event, &value);
        if (event == 11 && !pen) {
            pen = 1;
            valid_touch = 0;
        } else if (event == 8 && pen) {
            if (valid_touch)
                action = touched(x, y);
            pen = 0;
        }
        if (pen) {
            h1_u16 px, py;
            if (sample_touch(&px, &py)) {
                x = px;
                y = py;
                valid_touch = 1;
            }
        }
        if (event == H1_EVENT_KEY_UP && value == held)
            held = 0;
        if (event == H1_EVENT_KEY_DOWN && value != held) {
            held = value;
            switch (value) {
            case H1_KEY_BACK:
            case H1_KEY_ESCAPE:
                return;
            case H1_KEY_CONFIRM:
            case H1_KEY_ENTER:
                action = selected;
                break;
            case H1_KEY_LEFT:
            case H1_KEY_RIGHT:
                selected ^= 1;
                redraw = 1;
                break;
            case H1_KEY_UP:
            case H1_KEY_DOWN:
                selected ^= 2;
                redraw = 1;
                break;
            }
        }
        if (action == EXIT)
            return;
        if (action >= 0) {
            selected = action;
            perform((enum Action)action);
            redraw = 1;
        }
        if (redraw)
            paint();
        if (event == -1)
            delay(1);
    }
}

__attribute__((section(".text.h1_bda_entry")))
int h1_bda_main(void)
{
    if (compatible())
        h1_power_run(app_loop);
    return 0;
}
