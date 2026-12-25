// Owner: Time And Time Studio
// Minimal loopback HTTP server for TMA-Windows game exports.

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include "tma/app/tma_embedded_server.h"

namespace tma {
namespace {

constexpr int kMaxRequestBytes = 16 * 1024;

struct ServerContext {
  std::wstring game_dir;
  SOCKET listen_socket = INVALID_SOCKET;
};

std::wstring Utf8ToWide(std::string_view value) {
  if (value.empty()) return std::wstring();
  const int size = MultiByteToWideChar(CP_UTF8, 0, value.data(),
                                       static_cast<int>(value.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring result(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
                      result.data(), size);
  return result;
}

int HexValue(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

std::string PercentDecode(std::string_view value) {
  std::string out;
  out.reserve(value.size());
  for (size_t i = 0; i < value.size(); ++i) {
    if (value[i] == '%' && i + 2 < value.size()) {
      const int hi = HexValue(value[i + 1]);
      const int lo = HexValue(value[i + 2]);
      if (hi >= 0 && lo >= 0) {
        out.push_back(static_cast<char>((hi << 4) | lo));
        i += 2;
        continue;
      }
    }
    out.push_back(value[i]);
  }
  return out;
}

std::string LowerAscii(std::string value) {
  std::transform(value.begin(), value.end(), value.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return value;
}

const char* ContentTypeFor(const std::wstring& path) {
  const size_t dot = path.find_last_of(L'.');
  if (dot == std::wstring::npos) return "application/octet-stream";
  std::wstring ext = path.substr(dot);
  std::string narrow;
  narrow.reserve(ext.size());
  for (wchar_t c : ext) {
    if (c <= 0x7f) narrow.push_back(static_cast<char>(std::tolower(c)));
  }
  if (narrow == ".html" || narrow == ".htm") return "text/html; charset=utf-8";
  if (narrow == ".css") return "text/css; charset=utf-8";
  if (narrow == ".js" || narrow == ".mjs") return "text/javascript; charset=utf-8";
  if (narrow == ".json") return "application/json; charset=utf-8";
  if (narrow == ".png") return "image/png";
  if (narrow == ".jpg" || narrow == ".jpeg") return "image/jpeg";
  if (narrow == ".gif") return "image/gif";
  if (narrow == ".svg") return "image/svg+xml";
  if (narrow == ".ico") return "image/x-icon";
  if (narrow == ".webp") return "image/webp";
  if (narrow == ".bmp") return "image/bmp";
  if (narrow == ".woff") return "font/woff";
  if (narrow == ".woff2") return "font/woff2";
  if (narrow == ".ttf") return "font/ttf";
  if (narrow == ".wav") return "audio/wav";
  if (narrow == ".mp3") return "audio/mpeg";
  if (narrow == ".ogg") return "audio/ogg";
  if (narrow == ".glsl" || narrow == ".txt") return "text/plain; charset=utf-8";
  return "application/octet-stream";
}

void SendAll(SOCKET socket, std::string_view data) {
  while (!data.empty()) {
    const int sent = ::send(socket, data.data(), static_cast<int>(data.size()), 0);
    if (sent <= 0) return;
    data.remove_prefix(static_cast<size_t>(sent));
  }
}

void SendResponse(SOCKET socket, const char* status, const char* content_type,
                  const std::string& body) {
  std::string header = "HTTP/1.1 ";
  header += status;
  header += "\r\nContent-Type: ";
  header += content_type;
  header += "\r\nContent-Length: ";
  header += std::to_string(body.size());
  header += "\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n";
  SendAll(socket, header);
  if (!body.empty()) SendAll(socket, body);
}

bool ReadWholeFile(const std::wstring& path, std::string* data) {
  HANDLE file = CreateFileW(path.c_str(), GENERIC_READ,
                            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                            nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER size = {};
  if (!GetFileSizeEx(file, &size) || size.QuadPart < 0 || size.QuadPart > 256ll * 1024 * 1024) {
    CloseHandle(file);
    return false;
  }
  data->resize(static_cast<size_t>(size.QuadPart));
  size_t offset = 0;
  while (offset < data->size()) {
    DWORD read = 0;
    const DWORD chunk = static_cast<DWORD>(
        std::min<size_t>(data->size() - offset, 1024 * 1024));
    std::span<char> buffer(data->data(), data->size());
    if (!ReadFile(file, buffer.subspan(offset, chunk).data(), chunk, &read,
                  nullptr) ||
        read == 0) {
      CloseHandle(file);
      return false;
    }
    offset += read;
  }
  CloseHandle(file);
  return true;
}

bool HasParentTraversal(std::string_view target) {
  size_t start = 0;
  while (start < target.size()) {
    const size_t slash = target.find('/', start);
    const std::string_view part =
        target.substr(start, slash == std::string_view::npos ? target.size() - start
                                                             : slash - start);
    if (part == "..") return true;
    if (slash == std::string_view::npos) break;
    start = slash + 1;
  }
  return false;
}

void ServeClient(SOCKET client, const ServerContext& context) {
  std::string request;
  request.reserve(2048);
  char chunk[2048];
  while (request.size() < kMaxRequestBytes) {
    const int received = ::recv(client, chunk, sizeof(chunk), 0);
    if (received <= 0) break;
    request.append(chunk, static_cast<size_t>(received));
    if (request.find("\r\n\r\n") != std::string::npos) break;
    if (request.find("\r\n") != std::string::npos &&
        request.find("\r\n\r\n") == std::string::npos) {
      const size_t line_end = request.find("\r\n");
      if (line_end > 0) break;
    }
  }

  const size_t line_end = request.find("\r\n");
  const std::string_view first_line(request.data(),
                                    line_end == std::string::npos ? request.size() : line_end);
  if (first_line.rfind("GET ", 0) != 0) {
    SendResponse(client, "405 Method Not Allowed", "text/plain; charset=utf-8",
                 "Method Not Allowed");
    return;
  }
  const size_t space = first_line.find(' ', 4);
  if (space == std::string_view::npos) {
    SendResponse(client, "400 Bad Request", "text/plain; charset=utf-8",
                 "Bad Request");
    return;
  }
  std::string_view target = first_line.substr(4, space - 4);
  const size_t query = target.find('?');
  if (query != std::string_view::npos) target = target.substr(0, query);
  std::string decoded = PercentDecode(target);
  if (decoded.empty() || decoded[0] != '/') {
    SendResponse(client, "400 Bad Request", "text/plain; charset=utf-8",
                 "Bad Request");
    return;
  }
  while (!decoded.empty() && decoded.front() == '/') decoded.erase(decoded.begin());
  if (decoded.empty()) decoded = "index.html";
  if (HasParentTraversal(decoded) || decoded.find('\\') != std::string::npos ||
      decoded.find('\0') != std::string::npos) {
    SendResponse(client, "403 Forbidden", "text/plain; charset=utf-8",
                 "Forbidden");
    return;
  }

  std::wstring full = context.game_dir + L"\\" + Utf8ToWide(decoded);
  const DWORD attrs = GetFileAttributesW(full.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    SendResponse(client, "404 Not Found", "text/plain; charset=utf-8",
                 "Not Found");
    return;
  }
  if (attrs & FILE_ATTRIBUTE_DIRECTORY) {
    full += L"\\index.html";
    if (GetFileAttributesW(full.c_str()) == INVALID_FILE_ATTRIBUTES) {
      SendResponse(client, "404 Not Found", "text/plain; charset=utf-8",
                   "Not Found");
      return;
    }
  }

  std::string body;
  if (!ReadWholeFile(full, &body)) {
    SendResponse(client, "404 Not Found", "text/plain; charset=utf-8",
                 "Not Found");
    return;
  }
  SendResponse(client, "200 OK", ContentTypeFor(full), body);
}

DWORD WINAPI ServerThread(LPVOID parameter) {
  auto* context = static_cast<ServerContext*>(parameter);
  for (;;) {
    SOCKET client = accept(context->listen_socket, nullptr, nullptr);
    if (client == INVALID_SOCKET) continue;
    ServeClient(client, *context);
    closesocket(client);
  }
}

}  // namespace

std::string StartEmbeddedGameServer() {
  wchar_t exe_path[MAX_PATH] = {};
  const DWORD length = GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return std::string();
  std::wstring dir(exe_path, length);
  const size_t slash = dir.find_last_of(L"\\/");
  if (slash == std::wstring::npos) return std::string();
  dir.resize(slash);
  const std::wstring game_dir = dir + L"\\game";
  const std::wstring index = game_dir + L"\\index.html";
  if (GetFileAttributesW(index.c_str()) == INVALID_FILE_ATTRIBUTES) {
    return std::string();
  }

  WSADATA winsock = {};
  if (WSAStartup(MAKEWORD(2, 2), &winsock) != 0) return std::string();
  SOCKET listen_socket = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (listen_socket == INVALID_SOCKET) return std::string();

  sockaddr_in address = {};
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  address.sin_port = 0;
  if (bind(listen_socket, reinterpret_cast<sockaddr*>(&address), sizeof(address)) ==
      SOCKET_ERROR) {
    closesocket(listen_socket);
    return std::string();
  }
  int address_length = sizeof(address);
  if (getsockname(listen_socket, reinterpret_cast<sockaddr*>(&address),
                  &address_length) == SOCKET_ERROR ||
      listen(listen_socket, SOMAXCONN) == SOCKET_ERROR) {
    closesocket(listen_socket);
    return std::string();
  }

  auto* context = new ServerContext();
  context->game_dir = game_dir;
  context->listen_socket = listen_socket;
  HANDLE thread = CreateThread(nullptr, 0, ServerThread, context, 0, nullptr);
  if (!thread) {
    closesocket(listen_socket);
    delete context;
    return std::string();
  }
  CloseHandle(thread);
  return "http://127.0.0.1:" + std::to_string(ntohs(address.sin_port)) + "/";
}

}  // namespace tma
