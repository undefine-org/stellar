#ifndef LOOMUX_BRIDGING_HEADER_H
#define LOOMUX_BRIDGING_HEADER_H

#include <stddef.h>
#include <stdint.h>

int32_t enchant_ios_boot_ecimg(const char *files_dir, const uint8_t *ecimg_ptr, size_t ecimg_len);
int32_t enchant_ios_is_ready(void);
char *enchant_ios_eval(const char *code_ptr);
void enchant_ios_free_str(char *ptr);

#endif
