// Owner: Time And Time Studio
// Serves an exported TMG game from <exe dir>/game/ so a copied TMA-Windows
// executable can be launched directly as the exported game's .exe.

#ifndef TMA_APP_TMA_EMBEDDED_SERVER_H_
#define TMA_APP_TMA_EMBEDDED_SERVER_H_

#include <string>

namespace tma {

// Starts a loopback static HTTP server for <exe dir>/game/ when index.html is
// present and returns its base URL. Returns an empty string otherwise.
std::string StartEmbeddedGameServer();

}  // namespace tma

#endif  // TMA_APP_TMA_EMBEDDED_SERVER_H_
