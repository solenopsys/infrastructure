#ifndef ORGANIC_PLUGIN_H
#define ORGANIC_PLUGIN_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define ORGANIC_PLUGIN_ABI_VERSION 1u

typedef int32_t (*organic_plugin_call_fn)(
    const uint8_t *request_json,
    size_t request_json_len,
    uint8_t **response_json,
    size_t *response_json_len);

typedef void (*organic_plugin_free_response_fn)(
    uint8_t *response_json,
    size_t response_json_len);

typedef struct organic_plugin {
    uint32_t abi_version;
    const char *name;
    organic_plugin_call_fn call;
    organic_plugin_free_response_fn free_response;
} organic_plugin;

/* Every shared plugin exports this symbol. The descriptor must remain valid
 * until Organic unloads the library. Requests and responses are UTF-8 JSON. */
const organic_plugin *organic_plugin_v1(void);

#ifdef __cplusplus
}
#endif

#endif
