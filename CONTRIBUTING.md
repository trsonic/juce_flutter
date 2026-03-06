# Contributing to juce_flutter

Thanks for your interest in contributing! This project is experimental, so contributions of all kinds are welcome.

## Getting started

1. Fork the repo and clone your fork
2. Follow the build instructions in [README.md](README.md)
3. Create a feature branch from `main`

## Development setup

- macOS 13+ (arm64) or Windows 10+
- JUCE 7+ or 8+ (fetched automatically by CMake)
- Flutter SDK (for FlutterMacOS.framework / flutter_windows.dll + building Dart UI)
- CMake 3.22+

## Pull requests

- Keep PRs focused — one feature or fix per PR
- Test on at least one platform (macOS or Windows)
- Follow the existing code style (C++17, JUCE conventions)
- Update documentation if your change affects the public API

## Reporting issues

- Include your OS, JUCE version, Flutter version, and DAW (if applicable)
- For rendering issues, mention your GPU and whether you're using standalone or plugin mode
- Minimal reproduction steps are very helpful

## Code style

- C++17
- JUCE naming conventions (camelCase for methods, PascalCase for classes)
- Platform-specific code goes in `_mac.mm` / `_win.cpp` files
- Keep the public API minimal and documented in headers

## License

By contributing, you agree that your contributions will be licensed under the MIT License.
