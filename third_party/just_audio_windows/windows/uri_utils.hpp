#pragma once

#include <algorithm>
#include <stdexcept>
#include <string>
#include <string_view>

// Encodes literal space characters in a URI string as "%20" so that
// Windows::Foundation::Uri accepts URIs that contain unencoded spaces
// (e.g. local file paths like "file:///C:/My Files/song.mp3").
//
// Already percent-encoded sequences such as "%20" or "%E2%80%99" are never
// modified, because they contain no literal space character.
inline std::string EncodeSpacesInUri(const std::string& uri) {
  std::string encoded;
  // Reserve worst-case capacity (every char is a space → 3 chars each).
  encoded.reserve(uri.length() * 3);
  for (char c : uri) {
    if (c == ' ') {
      encoded += "%20";
    } else {
      encoded += c;
    }
  }
  return encoded;
}

// Decode the original UTF-8 bytes before WinRT's URI normalizer can interpret
// each non-ASCII escape as an individual character.
inline std::string WindowsPathFromFileUri(std::string_view uri) {
  if (uri.substr(0, 5) != "file:" || uri.find_first_of("?#") != uri.npos) {
    throw std::invalid_argument("Invalid file URI");
  }
  auto path = uri.substr(5);
  std::string decoded;
  if (path.substr(0, 2) == "//") {
    path.remove_prefix(2);
    const auto separator = path.find('/');
    if (separator == path.npos) throw std::invalid_argument("File URI has no path");
    const auto host = path.substr(0, separator);
    if (!host.empty() && host != "localhost") decoded = "//";
    if (decoded.empty()) path.remove_prefix(separator);
  }
  if (decoded.empty()) {
    if (path.size() < 4 || path[0] != '/' || path[2] != ':' || path[3] != '/') {
      throw std::invalid_argument("File URI must contain an absolute drive path");
    }
    path.remove_prefix(1);
  }

  const auto hex = [](char digit) -> int {
    if (digit >= '0' && digit <= '9') return digit - '0';
    if (digit >= 'a' && digit <= 'f') return digit - 'a' + 10;
    if (digit >= 'A' && digit <= 'F') return digit - 'A' + 10;
    return -1;
  };
  for (size_t i = 0; i < path.size(); ++i) {
    if (path[i] != '%') {
      decoded.push_back(path[i]);
      continue;
    }
    const auto high = i + 2 < path.size() ? hex(path[i + 1]) : -1;
    const auto low = i + 2 < path.size() ? hex(path[i + 2]) : -1;
    if (high < 0 || low < 0 || (high == 0 && low == 0)) {
      throw std::invalid_argument("Invalid file URI escape");
    }
    decoded.push_back(static_cast<char>(high * 16 + low));
    i += 2;
  }
  std::replace(decoded.begin(), decoded.end(), '/', '\\');
  return decoded;
}
