# Plugin ABI

Shared C ABI for native plugins loaded by Organic. Plugins receive a JSON request and return a plugin-owned JSON response, which the host releases through the plugin's `free_response` callback.

The C declarations are in `include/organic_plugin.h`; matching Zig declarations are in `src/root.zig`.
