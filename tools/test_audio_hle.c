/*
 * Browser-free test for the Nina Miles HLE and its real PCM output path.
 *
 * The production hle_nina.c is included directly so the decoder, handle code,
 * engine play triggers and mixer are the real functions used by the WASM
 * build.  Only the host boundary (guest memory, allocator, scheduler and the
 * browser audio callback) is replaced with small deterministic stubs.
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "hle_nina.c"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "audio HLE check failed at %s:%d: %s\n", __FILE__, __LINE__, #x); exit(1); } } while (0)

/* ---- minimal runtime host ------------------------------------------------ */

#define TEST_MEM_SIZE (16u * 1024u * 1024u)
#define TEST_HEAP_BASE 0x00010000u
#define TEST_STACK_BASE 0x00080000u

uint8_t* MEM;
uint64_t MEM_SIZE;
const int RT_G32 = 1;

static uint64_t heap_next;
static int audio_opened, audio_rate, mixer_threads, audio_writes;
static uint64_t audio_frames_total;
static float audio_capture[MSS_PASS * 2];
static uint64_t test_ticks_ns = 1000000000ull;

uint64_t g_alloc(uint64_t n)
{
    uint64_t p = heap_next;
    heap_next += (n + 15ull) & ~15ull;
    CHECK(heap_next < MEM_SIZE);
    memset(MEM + p, 0, (size_t)n);
    return p;
}

uint64_t g_calloc(uint64_t n) { return g_alloc(n); }
void g_free(uint64_t p) { (void)p; }

uint64_t g_strdup(const char* s)
{
    size_t n = strlen(s) + 1;
    uint64_t p = g_alloc(n);
    memcpy(MEM + p, s, n);
    return p;
}

int host_audio_open(int rate) { audio_opened++; audio_rate = rate; return 1; }
int host_audio_queued(void) { return 0; }
void host_audio_write(const float* frames, int count)
{
    CHECK(count >= 1 && count <= MSS_MIX_MAX);
    /* The wall-clock tick may produce more than one 10 ms pass; the test
     * capture only needs the first MSS_PASS frames for peak checks. */
    int captured = count < MSS_PASS ? count : MSS_PASS;
    memcpy(audio_capture, frames, (size_t)captured * 2u * sizeof(float));
    audio_writes++;
    audio_frames_total += (uint64_t)count;
}

void host_log(const char* fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    (void)fmt;
    (void)ap;
    va_end(ap);
}
uint64_t host_ticks_ns(void) { return test_ticks_ns; }
int host_query_flag(const char* name) { (void)name; return 0; }
double host_query_hex(const char* name) { (void)name; return 0; }
void host_browser_turned(void) {}

static GThread fake_thread;
GThread* sched_create(uint64_t start, uint64_t param, int suspended)
{
    (void)start; (void)param; (void)suspended;
    mixer_threads++;
    return &fake_thread;
}
void sched_set_prio(void) {}
void sched_sleep(CPU* c, uint32_t ms) { (void)c; (void)ms; }

uint64_t rt_dyn_thunk(GuestFn fn, const char* name) { (void)fn; (void)name; return 0; }
uint64_t rt_dyn_thunk_n(GuestFn fn, const char* name, int nargs) { (void)fn; (void)name; (void)nargs; return 0; }
uint64_t rt_invoke(CPU* c, uint64_t fn, int n, const uint64_t* args) { (void)c; (void)fn; (void)n; (void)args; return 0; }
uint64_t rt_thunk_by_name(const char* name) { (void)name; return 0; }
void hle_CreateFileA(CPU* c) { (void)c; }
void hle_DirectInput8Create(CPU* c) { (void)c; }

/* ---- helpers ------------------------------------------------------------- */

static uint64_t call_hle(void (*fn)(CPU*), uint64_t a1, uint64_t a2, uint64_t a3,
                         uint64_t a4, uint64_t a5, uint64_t a6)
{
    CPU c;
    memset(&c, 0, sizeof c);
    c.r[4] = TEST_STACK_BASE;
    ST64(c.r[4] + 8ull, a1);
    ST64(c.r[4] + 16ull, a2);
    ST64(c.r[4] + 24ull, a3);
    ST64(c.r[4] + 32ull, a4);
    ST64(c.r[4] + 40ull, a5);
    ST64(c.r[4] + 48ull, a6);
    c.r[1] = a1;
    c.r[2] = a2;
    c.r[8] = a3;
    c.r[9] = a4;
    fn(&c);
    return c.r[0];
}

static uint64_t put_wav(const int16_t* samples, uint32_t n, int rate, int channels,
                        int* out_len)
{
    uint32_t data_len = n * (uint32_t)channels * 2u;
    uint32_t total = 44u + data_len;
    uint8_t hdr[44];
    memset(hdr, 0, sizeof hdr);
    memcpy(hdr, "RIFF", 4);
    hdr[4] = (uint8_t)(36u + data_len);
    hdr[5] = (uint8_t)((36u + data_len) >> 8);
    hdr[6] = (uint8_t)((36u + data_len) >> 16);
    hdr[7] = (uint8_t)((36u + data_len) >> 24);
    memcpy(hdr + 8, "WAVE", 4);
    memcpy(hdr + 12, "fmt ", 4);
    hdr[16] = 16;
    hdr[20] = (uint8_t)WAVE_FORMAT_PCM;
    hdr[22] = (uint8_t)channels;
    hdr[24] = (uint8_t)rate;
    hdr[25] = (uint8_t)(rate >> 8);
    hdr[26] = (uint8_t)(rate >> 16);
    hdr[27] = (uint8_t)(rate >> 24);
    uint32_t byte_rate = (uint32_t)rate * (uint32_t)channels * 2u;
    for (int i = 0; i < 4; i++) hdr[28 + i] = (uint8_t)(byte_rate >> (8 * i));
    hdr[32] = (uint8_t)(channels * 2);
    hdr[34] = 16;
    memcpy(hdr + 36, "data", 4);
    for (int i = 0; i < 4; i++) hdr[40 + i] = (uint8_t)(data_len >> (8 * i));

    uint64_t p = g_alloc(total);
    memcpy(MEM + p, hdr, sizeof hdr);
    memcpy(MEM + p + 44u, samples, data_len);
    *out_len = (int)total;
    return p;
}

static float peak_capture(void)
{
    float peak = 0;
    for (int i = 0; i < MSS_PASS * 2; i++) {
        float v = audio_capture[i] < 0 ? -audio_capture[i] : audio_capture[i];
        if (v > peak) peak = v;
    }
    return peak;
}

/* ---- tests --------------------------------------------------------------- */

static void test_decoders(void)
{
    uint8_t pcm8[4] = { 0, 64, 128, 192 };
    uint32_t frames = 0;
    int16_t* pcm = mss_decode_to_pcm16(WAVE_FORMAT_PCM, pcm8, sizeof pcm8, 1, 8, 0, &frames);
    CHECK(pcm && frames == 4);
    CHECK(pcm[0] == -32768);
    CHECK(pcm[1] == -16384);
    CHECK(pcm[2] == 0);
    CHECK(pcm[3] == 16384);
    free(pcm);

    int16_t wav_samples[5] = { 0, 1000, -1000, 32767, -32768 };
    int wav_len = 0;
    uint64_t wav = put_wav(wav_samples, 5, 22050, 1, &wav_len);
    int rate = 0, channels = 0;
    frames = 0;
    pcm = mss_parse_wav(MEM + wav, (uint32_t)wav_len, &rate, &channels, &frames);
    CHECK(pcm && rate == 22050 && channels == 1 && frames == 5);
    CHECK(memcmp(pcm, wav_samples, sizeof wav_samples) == 0);
    free(pcm);

    /* One mono IMA block: predictor 0, index 0, nibbles 0 and 1 -> 0, 0, 1. */
    uint8_t ima[5] = { 0, 0, 0, 0, 0x10 };
    frames = 0;
    pcm = mss_decode_ima(ima, sizeof ima, 1, sizeof ima, &frames);
    CHECK(pcm && frames == 3);
    CHECK(pcm[0] == 0 && pcm[1] == 0 && pcm[2] == 1);
    free(pcm);

    printf("AUDIO_DECODE_OK\n");
}

static uint64_t make_ramp(uint32_t frames, uint32_t start, int16_t value)
{
    uint64_t p = g_alloc(frames * 2u);
    for (uint32_t i = 0; i < frames; i++) {
        int16_t v = i < start ? 0 : value;
        memcpy(MEM + p + i * 2u, &v, 2);
    }
    return p;
}

static void test_2d_play_and_seek(void)
{
    uint64_t h = call_hle(hle_AIL_allocate_sample_handle, 0, 0, 0, 0, 0, 0);
    CHECK(h && LD32(h) == MSS_MAGIC_2D && LD32(h + 4) == 0);
    CHECK(call_hle(hle_AIL_init_sample, h, 0, 0, 0, 0, 0) == 0);

    uint32_t frames = 2205;                 /* 100 ms at 22.05 kHz */
    uint64_t pcm = make_ramp(frames, 1102, 20000);
    CHECK(call_hle(hle_AIL_set_sample_address, h, pcm, frames * 2u, 0, 0, 0) == 1);
    CHECK(call_hle(hle_AIL_set_sample_type, h, DIG_F_MONO_16, 0, 0, 0, 0) == 0);
    CHECK(call_hle(hle_AIL_set_sample_loop_count, h, 1, 0, 0, 0, 0) == 0);
    CHECK(call_hle(hle_AIL_set_sample_volume, h, 127, 0, 0, 0, 0) == 0);
    CHECK(call_hle(hle_AIL_set_sample_pan, h, 64, 0, 0, 0, 0) == 0);

    /* The engine seeks, then resumes; a finished sample must not restart at 0. */
    CHECK(g_smp2d[0].status == SMP_DONE);
    CHECK(call_hle(hle_AIL_set_sample_ms_position, h, 50, 0, 0, 0, 0) == 0);
    CHECK(call_hle(hle_AIL_resume_sample, h, 0, 0, 0, 0, 0) == 0);
    CHECK(g_smp2d[0].status == SMP_PLAYING);
    CHECK(g_smp2d[0].pos > 1100.0);

    memset(audio_capture, 0, sizeof audio_capture);
    int before = audio_writes;
    mss_mix_pass();
    CHECK(audio_writes == before + 1);
    CHECK(audio_frames_total >= MSS_PASS);
    CHECK(audio_capture[0] > 0.5f);         /* not silence, and not frame 0 */
    CHECK(audio_capture[1] > 0.5f);         /* the mixer clips to [-1, 1] */
    printf("AUDIO_2D_SEEK_MIX_OK\n");
}

static void test_3d_and_stream_triggers(void)
{
    uint64_t h3d = call_hle(hle_AIL_allocate_3D_sample_handle, 0, 0, 0, 0, 0, 0);
    CHECK(h3d && LD32(h3d) == MSS_MAGIC_3D && LD32(h3d + 4) == 0);
    uint64_t pcm = make_ramp(1024, 0, 12000);
    free(g_smp3d[0].pcm);
    g_smp3d[0].pcm = (int16_t*)malloc(1024 * 2u);
    memcpy(g_smp3d[0].pcm, MEM + pcm, 1024 * 2u);
    g_smp3d[0].frames = 1024;
    g_smp3d[0].channels = 1;
    g_smp3d[0].rate = 22050;
    g_smp3d[0].volume = 127;
    g_smp3d[0].loop_count = 1;
    g_smp3d[0].status = SMP_DONE;

    CHECK(call_hle(hle_AIL_3D_sample_status, h3d, 0, 0, 0, 0, 0) == SMP_DONE);
    CHECK(call_hle(hle_AIL_start_3D_sample, h3d, 0, 0, 0, 0, 0) == 0);
    CHECK(g_smp3d[0].status == SMP_PLAYING && g_smp3d[0].pos == 0);

    CHECK(call_hle(hle_AIL_set_3D_sample_offset, h3d, 200, 0, 0, 0, 0) == 0);
    CHECK(g_smp3d[0].pos == 100.0 && g_smp3d[0].seek_set);
    CHECK(call_hle(hle_AIL_resume_3D_sample, h3d, 0, 0, 0, 0, 0) == 0);
    CHECK(g_smp3d[0].status == SMP_PLAYING && g_smp3d[0].pos == 100.0);
    CHECK(!g_smp3d[0].seek_set);

    /* Stream playback is started directly, or by seeking then unpausing. */
    NinaStream* st = &g_streams[0];
    memset(st, 0, sizeof *st);
    st->allocated = 1;
    st->status = SMP_STOPPED;
    st->frames = 1024;
    st->channels = 1;
    st->rate = 22050;
    st->volume = 127;
    st->pan = 64;
    st->loop_count = 1;
    uint64_t hs = mss_handle_new(MSS_MAGIC_STREAM, 0);
    CHECK(hs);

    CHECK(call_hle(hle_AIL_start_stream, hs, 0, 0, 0, 0, 0) == 0);
    CHECK(st->status == SMP_PLAYING && st->pos == 0);
    CHECK(call_hle(hle_AIL_set_stream_ms_position, hs, 50, 0, 0, 0, 0) == 0);
    CHECK(call_hle(hle_AIL_pause_stream, hs, 0, 0, 0, 0, 0) == 0);
    CHECK(st->status == SMP_PLAYING);
    CHECK(st->pos > 1100.0 && !st->seek_set);

    memset(audio_capture, 0, sizeof audio_capture);
    mss_mix_pass();
    CHECK(peak_capture() > 0.5f);
    printf("AUDIO_3D_STREAM_TRIGGERS_OK\n");
}

static void test_main_thread_tick(void)
{
    /* UEW_NO_ASYNC has no mixer coroutine; nr_mss_tick() is what sched_tick()
     * calls to keep the shared PCM ring fed. */
    int before = audio_writes;
    /* The first call initializes the wall clock; later calls produce frames for
     * the time that actually elapsed instead of one fixed 10 ms pass. */
    nr_mss_tick();
    CHECK(audio_writes == before);
    nr_mss_tick();
    CHECK(audio_writes == before);              /* sub-millisecond poll throttle */
    test_ticks_ns += 5000000ull;
    nr_mss_tick();
    CHECK(audio_writes == before + 1);
    printf("AUDIO_MAIN_TICK_OK\n");
}

int main(void)
{
    MEM = (uint8_t*)malloc(TEST_MEM_SIZE);
    CHECK(MEM);
    MEM_SIZE = TEST_MEM_SIZE;
    heap_next = TEST_HEAP_BASE;

    CHECK(call_hle(hle_AIL_startup, 0, 0, 0, 0, 0, 0) == 1);
    CHECK(call_hle(hle_AIL_waveOutOpen, 0, 0, 0, 0, 0, 0) == 0);
    CHECK(audio_opened == 1);
    CHECK(audio_rate == MSS_RATE);
#if defined(UEW_NO_ASYNC)
    CHECK(mixer_threads == 0);                 /* main-thread tick owns the mixer */
#else
    CHECK(mixer_threads == 1);
#endif

    test_decoders();
    test_2d_play_and_seek();
    test_3d_and_stream_triggers();
#if defined(UEW_NO_ASYNC)
    test_main_thread_tick();
#endif

    free(MEM);
    printf("AUDIO_HLE_TEST_OK\n");
    return 0;
}
