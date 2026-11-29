#include <stdint.h>
#include <stddef.h>

/* JS-side VFS seam. Mirrors native CBaseRezFile::Read(filePos, itemOffset, size, dst). */
extern uint32_t rez_read_raw(uint32_t archiveId, uint32_t filePos,
                             uint32_t itemOffset, uint32_t size,
                             uint32_t dstPtr);

static uint8_t rez_static_buf[64];

uint32_t rez_read_into_static(uint32_t archiveId, uint32_t filePos,
                              uint32_t itemOffset, uint32_t size) {
  if (size > sizeof(rez_static_buf)) return 0;
  for (size_t i = 0; i < sizeof(rez_static_buf); i++) rez_static_buf[i] = 0;
  return rez_read_raw(archiveId, filePos, itemOffset, size,
                      (uint32_t)(uintptr_t)rez_static_buf);
}

uint8_t *rez_static_ptr(void) { return rez_static_buf; }
uint32_t rez_static_capacity(void) { return (uint32_t)sizeof(rez_static_buf); }
