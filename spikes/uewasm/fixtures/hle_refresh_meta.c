#include "host.h"
#include "funcs.h"

/* Minimal fixture for tools/test_hle_refresh.sh: the import names that used
 * to defeat uewrecomp refresh (decorated stdcall, Winsock ordinals) plus one
 * deliberately unresolved import. */
const uint64_t IMAGE_LO = 0x400000ull, IMAGE_HI = 0x500000ull, GUEST_MEM_MB = 256ull;
const int RT_G32 = 1;
const ModuleInfo rt_modules[] = {{"fixture.exe", 0x400000ull, 0x1000ull, 0x1000ull, 0, 0, 0, 0, 0, 0, 0}};
const size_t rt_module_count = 1;
const uint64_t rt_tls_callbacks[] = {0};
const Thunk rt_thunks[] = {
    {NULL, "DirectInputCreateA", "dinput.dll", NULL},
    {NULL, "lstrcpyA", "kernel32.dll", NULL},
    {NULL, "OpenFile", "kernel32.dll", NULL},
    {NULL, "_AIL_startup@0", "mss32.dll", NULL},
    {NULL, "_AIL_waveOutOpen@16", "mss32.dll", NULL},
    {NULL, "_AIL_resume_sample@4", "mss32.dll", NULL},
    {NULL, "_AIL_set_sample_ms_position@8", "mss32.dll", NULL},
    {NULL, "_AIL_start_3D_sample@4", "mss32.dll", NULL},
    {NULL, "_AIL_set_3D_sample_offset@8", "mss32.dll", NULL},
    {NULL, "_AIL_resume_3D_sample@4", "mss32.dll", NULL},
    {NULL, "_AIL_start_stream@4", "mss32.dll", NULL},
    {NULL, "_AIL_set_stream_ms_position@8", "mss32.dll", NULL},
    {NULL, "_AIL_pause_stream@8", "mss32.dll", NULL},
    {NULL, "_AIL_3D_sample_status@4", "mss32.dll", NULL},
    {NULL, "_AIL_ms_count@0", "mss32.dll", NULL},
    {NULL, "#2", "wsock32.dll", NULL},
    {NULL, "#115", "wsock32.dll", NULL},
    {NULL, "#151", "wsock32.dll", NULL},
    {NULL, "UnknownThing", "x.dll", NULL},
};
const size_t rt_thunk_count = 19;
const unsigned short rt_thunk_pops[] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0};
