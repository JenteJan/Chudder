#include "external_open_channel.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <shlobj.h>

#include <utility>

#include "utils.h"

#pragma comment(lib, "advapi32.lib")
#pragma comment(lib, "shell32.lib")

namespace {

// Marks the main window of every running copy, so a new start can find one.
constexpr wchar_t kTargetProperty[] = L"ChudderExternalOpenTarget";

// Held by every running copy (see ForwardToRunningCopy).
constexpr wchar_t kStartMutex[] = L"Local\\ChudderExternalOpenStart";

// WM_COPYDATA's tag for a list of files: the paths in UTF-16, each ended by
// a null.
constexpr ULONG_PTR kFilesTag = 0x43484446;  // "CHDF"

// What Windows knows Chudder by for video files. The installer
// (windows_setup.iss) writes the same keys; keep the two alike.
constexpr wchar_t kProgId[] = L"Chudder.Video";
constexpr wchar_t kAppName[] = L"Chudder";
constexpr wchar_t kExeName[] = L"chudder.exe";
constexpr wchar_t kClasses[] = L"Software\\Classes\\";
constexpr wchar_t kCapabilities[] = L"Software\\Chudder\\Capabilities";
constexpr wchar_t kRegisteredApplications[] =
    L"Software\\RegisteredApplications";

// The video types: those the Local files library lists
// (lib/models/local_media/local_media_scanner.dart).
const wchar_t* const kExtensions[] = {
    L".mkv", L".mp4", L".m4v",  L".avi", L".mov", L".wmv",
    L".webm", L".ts",  L".m2ts", L".mts", L".mpg", L".mpeg",
    L".flv", L".ogv", L".3gp",  L".divx"};

std::wstring ExePath() {
  wchar_t path[MAX_PATH * 4];
  const DWORD length =
      ::GetModuleFileNameW(nullptr, path, static_cast<DWORD>(std::size(path)));
  return std::wstring(path, length);
}

std::wstring OpenCommand(const std::wstring& exe) {
  return L"\"" + exe + L"\" \"%1\"";
}

bool SetString(HKEY root, const std::wstring& key, const wchar_t* name,
               const std::wstring& value) {
  return ::RegSetKeyValueW(
             root, key.c_str(), name, REG_SZ, value.c_str(),
             static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t))) ==
         ERROR_SUCCESS;
}

std::wstring ReadString(HKEY root, const std::wstring& key,
                        const wchar_t* name) {
  wchar_t value[MAX_PATH * 4];
  DWORD size = sizeof(value);
  if (::RegGetValueW(root, key.c_str(), name, RRF_RT_REG_SZ, nullptr, value,
                     &size) != ERROR_SUCCESS) {
    return L"";
  }
  return value;
}

bool Listed(HKEY root) {
  return !ReadString(root, kRegisteredApplications, kAppName).empty();
}

// The copy the account's listing opens files with is this one.
bool ListingIsThisCopy() {
  const std::wstring command = ReadString(
      HKEY_CURRENT_USER,
      std::wstring(kClasses) + kProgId + L"\\shell\\open\\command", nullptr);
  return !command.empty() &&
         ::CompareStringOrdinal(command.c_str(), -1,
                                OpenCommand(ExePath()).c_str(), -1,
                                TRUE) == CSTR_EQUAL;
}

// Set by "Remove from Windows", cleared by a listing: a copy started after a
// removal does not list itself again. Outside the Capabilities key, which the
// removal deletes.
constexpr wchar_t kChudderKey[] = L"Software\\Chudder";
constexpr wchar_t kRemovedValue[] = L"VideoListingRemoved";

bool ListingRemovedByUser() {
  return !ReadString(HKEY_CURRENT_USER, kChudderKey, kRemovedValue).empty();
}

// The account's listing opens a copy that is no longer there (a zip moved
// or deleted, an old build folder).
bool ListingIsGone() {
  const std::wstring command = ReadString(
      HKEY_CURRENT_USER,
      std::wstring(kClasses) + kProgId + L"\\shell\\open\\command", nullptr);
  if (command.size() < 2 || command[0] != L'"') {
    return false;
  }
  const auto end = command.find(L'"', 1);
  if (end == std::wstring::npos) {
    return false;
  }
  const DWORD attributes =
      ::GetFileAttributesW(command.substr(1, end - 1).c_str());
  return attributes == INVALID_FILE_ATTRIBUTES;
}

// Installed with the installer, whose uninstaller takes its listing away
// (Inno names it unins000.exe, or a later number).
bool Installed() {
  std::wstring exe = ExePath();
  const auto slash = exe.find_last_of(L"\\/");
  const std::wstring pattern =
      exe.substr(0, slash == std::wstring::npos ? 0 : slash + 1) +
      L"unins*.exe";
  WIN32_FIND_DATAW found;
  const HANDLE search = ::FindFirstFileW(pattern.c_str(), &found);
  if (search == INVALID_HANDLE_VALUE) {
    return false;
  }
  ::FindClose(search);
  return true;
}

// An existing file (not a folder) at [path].
bool IsFile(const wchar_t* path) {
  const DWORD attributes = ::GetFileAttributesW(path);
  return attributes != INVALID_FILE_ATTRIBUTES &&
         (attributes & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

// Deletes [key] when nothing is left in it.
void DeleteIfEmpty(const std::wstring& key) {
  HKEY handle;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, key.c_str(), 0, KEY_READ, &handle) !=
      ERROR_SUCCESS) {
    return;
  }
  DWORD subkeys = 0;
  DWORD values = 0;
  const LSTATUS status =
      ::RegQueryInfoKeyW(handle, nullptr, nullptr, nullptr, &subkeys, nullptr,
                         nullptr, &values, nullptr, nullptr, nullptr, nullptr);
  ::RegCloseKey(handle);
  if (status == ERROR_SUCCESS && subkeys == 0 && values == 0) {
    ::RegDeleteKeyW(HKEY_CURRENT_USER, key.c_str());
  }
}

// For the user's account (HKCU): what the installer writes for a per-user
// install. Adds Chudder to "Open with" and to Settings > Default apps; it
// takes no default from anyone, which Windows leaves to the user.
bool ListForVideo() {
  const std::wstring exe = ExePath();
  const std::wstring classes = kClasses;
  const std::wstring prog_id = classes + kProgId;
  const std::wstring application = classes + L"Applications\\" + kExeName;
  const std::wstring icon = L"\"" + exe + L"\",0";
  bool ok = SetString(HKEY_CURRENT_USER, prog_id, nullptr, L"Video") &&
            SetString(HKEY_CURRENT_USER, prog_id, L"FriendlyTypeName",
                      L"Video") &&
            SetString(HKEY_CURRENT_USER, prog_id + L"\\DefaultIcon", nullptr,
                      icon) &&
            SetString(HKEY_CURRENT_USER, prog_id + L"\\shell\\open\\command",
                      nullptr, OpenCommand(exe)) &&
            SetString(HKEY_CURRENT_USER, application, L"FriendlyAppName",
                      kAppName) &&
            SetString(HKEY_CURRENT_USER,
                      application + L"\\shell\\open\\command", nullptr,
                      OpenCommand(exe)) &&
            SetString(HKEY_CURRENT_USER, kCapabilities, L"ApplicationName",
                      kAppName) &&
            SetString(HKEY_CURRENT_USER, kCapabilities,
                      L"ApplicationDescription",
                      L"Plays your Jellyfin library and the video files on "
                      L"this PC.") &&
            SetString(HKEY_CURRENT_USER, kCapabilities, L"ApplicationIcon",
                      icon);
  for (const wchar_t* extension : kExtensions) {
    ok = ok &&
         SetString(HKEY_CURRENT_USER, application + L"\\SupportedTypes",
                   extension, L"") &&
         SetString(HKEY_CURRENT_USER,
                   classes + extension + L"\\OpenWithProgids", kProgId, L"") &&
         SetString(HKEY_CURRENT_USER,
                   std::wstring(kCapabilities) + L"\\FileAssociations",
                   extension, kProgId);
  }
  ok = ok && SetString(HKEY_CURRENT_USER, kRegisteredApplications, kAppName,
                       kCapabilities);
  ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kChudderKey, kRemovedValue);
  ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  return ok;
}

// Once, at start: a copy nothing lists yet (no installer ran, and no copy
// listed itself for the account) or whose account listing opens a copy that
// is gone lists itself, so it is under "Open with" and in Default apps
// without a trip to its settings. It takes no default from anyone, and it
// stays away after "Remove from Windows".
void ListForVideoIfUnlisted() {
  if (ListingRemovedByUser()) {
    return;
  }
  const bool user_listed = Listed(HKEY_CURRENT_USER);
  const bool needs_listing =
      user_listed ? (!ListingIsThisCopy() && ListingIsGone())
                  : !Listed(HKEY_LOCAL_MACHINE);
  if (needs_listing) {
    ListForVideo();
  }
}

// Everything ListForVideo wrote, and nothing else: a type's own default and
// the other apps under it stay.
bool UnlistForVideo() {
  const std::wstring classes = kClasses;
  ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRegisteredApplications, kAppName);
  ::RegDeleteTreeW(HKEY_CURRENT_USER, kCapabilities);
  for (const wchar_t* extension : kExtensions) {
    const std::wstring type = classes + extension;
    ::RegDeleteKeyValueW(HKEY_CURRENT_USER,
                         (type + L"\\OpenWithProgids").c_str(), kProgId);
    // Keys only Chudder's listing made go too; a type's own stay.
    DeleteIfEmpty(type + L"\\OpenWithProgids");
    DeleteIfEmpty(type);
  }
  ::RegDeleteTreeW(HKEY_CURRENT_USER,
                   (classes + L"Applications\\" + kExeName).c_str());
  SetString(HKEY_CURRENT_USER, kChudderKey, kRemovedValue, L"1");
  const LSTATUS status =
      ::RegDeleteTreeW(HKEY_CURRENT_USER, (classes + kProgId).c_str());
  ::SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nullptr, nullptr);
  return status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND;
}

// Settings > Default apps, on Chudder's own page where Windows has one (it
// takes the RegisteredApplications name, per account or per machine).
bool OpenDefaultApps() {
  std::wstring uri = L"ms-settings:defaultapps";
  if (Listed(HKEY_CURRENT_USER)) {
    uri += std::wstring(L"?registeredAppUser=") + kAppName;
  } else if (Listed(HKEY_LOCAL_MACHINE)) {
    uri += std::wstring(L"?registeredAppMachine=") + kAppName;
  }
  return reinterpret_cast<INT_PTR>(::ShellExecuteW(
             nullptr, L"open", uri.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) >
         32;
}

}  // namespace

ExternalOpenChannel::ExternalOpenChannel(flutter::FlutterEngine* engine,
                                         HWND window)
    : window_(window) {
  ::SetPropW(window_, kTargetProperty, reinterpret_cast<HANDLE>(1));
  ListForVideoIfUnlisted();
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      engine->messenger(), "uk.jentejan.chudder/external_open",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const std::string& method = call.method_name();
    if (method == "ready") {
      ready_ = true;
      flutter::EncodableList files;
      for (auto& file : pending_) {
        files.emplace_back(std::move(file));
      }
      pending_.clear();
      result->Success(flutter::EncodableValue(std::move(files)));
    } else if (method == "defaultPlayerStatus") {
      const bool user_listed = Listed(HKEY_CURRENT_USER);
      const bool user_listing_here = user_listed && ListingIsThisCopy();
      // Listed for this copy, or for the machine's installed one. An account
      // listing that opens another copy (a zip moved or replaced since) is
      // not: listing again points it here.
      const bool listed = user_listing_here ||
                          (!user_listed && Listed(HKEY_LOCAL_MACHINE));
      result->Success(flutter::EncodableValue(flutter::EncodableMap{
          {flutter::EncodableValue("listed"), flutter::EncodableValue(listed)},
          {flutter::EncodableValue("canList"),
           flutter::EncodableValue(!listed)},
          {flutter::EncodableValue("canUnlist"),
           flutter::EncodableValue(user_listing_here && !Installed())},
      }));
    } else if (method == "listForVideo") {
      result->Success(flutter::EncodableValue(ListForVideo()));
    } else if (method == "unlistForVideo") {
      result->Success(flutter::EncodableValue(UnlistForVideo()));
    } else if (method == "openDefaultApps") {
      result->Success(flutter::EncodableValue(OpenDefaultApps()));
    } else {
      result->NotImplemented();
    }
  });
}

ExternalOpenChannel::~ExternalOpenChannel() {
  if (::IsWindow(window_)) {
    ::RemovePropW(window_, kTargetProperty);
  }
}

bool ExternalOpenChannel::OnWindowMessage(HWND hwnd, UINT message,
                                          WPARAM wparam, LPARAM lparam,
                                          LRESULT* result) {
  if (message != WM_COPYDATA) {
    return false;
  }
  const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
  if (data == nullptr || data->dwData != kFilesTag) {
    return false;
  }
  // Any program on the desktop can send this: a sane size, and only files
  // that are there.
  constexpr DWORD kMaxBytes = 1 << 20;
  if (data->lpData == nullptr || data->cbData == 0 ||
      data->cbData > kMaxBytes) {
    *result = FALSE;
    return true;
  }
  std::vector<std::string> files;
  const auto* text = static_cast<const wchar_t*>(data->lpData);
  const size_t count = data->cbData / sizeof(wchar_t);
  size_t start = 0;
  for (size_t i = 0; i < count; i++) {
    if (text[i] != L'\0') {
      continue;
    }
    if (i > start) {
      const std::wstring path(text + start, i - start);
      if (IsFile(path.c_str())) {
        files.push_back(Utf8FromUtf16(path.c_str()));
      }
    }
    start = i + 1;
  }
  Deliver(std::move(files));

  // To the front: the user just asked for it. The sender allowed it
  // (AllowSetForegroundWindow) while it still had the right from the shell.
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  }
  ::SetForegroundWindow(hwnd);
  *result = TRUE;
  return true;
}

void ExternalOpenChannel::Deliver(std::vector<std::string> files) {
  if (files.empty()) {
    return;
  }
  if (!ready_) {
    pending_.insert(pending_.end(), files.begin(), files.end());
    return;
  }
  flutter::EncodableList list;
  for (auto& file : files) {
    list.emplace_back(std::move(file));
  }
  channel_->InvokeMethod(
      "open", std::make_unique<flutter::EncodableValue>(std::move(list)));
}

std::vector<std::wstring> ExternalOpenChannel::FilesInArguments() {
  std::vector<std::wstring> files;
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return files;
  }
  for (int i = 1; i < argc; i++) {
    const wchar_t* argument = argv[i];
    if (argument[0] == L'-' || !IsFile(argument)) {
      continue;
    }
    wchar_t full[MAX_PATH * 4];
    const DWORD length = ::GetFullPathNameW(
        argument, static_cast<DWORD>(std::size(full)), full, nullptr);
    files.emplace_back(length > 0 && length < std::size(full) ? full
                                                              : argument);
  }
  ::LocalFree(argv);
  return files;
}

bool ExternalOpenChannel::ForwardToRunningCopy(
    const std::vector<std::wstring>& files) {
  // Every copy holds the start mutex for its life, so a copy started with
  // files can tell one that is still starting (Explorer starts one process
  // per selected file, at once) from none at all.
  static HANDLE start_mutex = nullptr;
  static bool another_copy = false;
  if (start_mutex == nullptr) {
    start_mutex = ::CreateMutexW(nullptr, FALSE, kStartMutex);
    another_copy = ::GetLastError() == ERROR_ALREADY_EXISTS;
  }
  if (files.empty() || !another_copy) {
    return false;
  }
  // The front-most copy: the one the user was last in. One that is still
  // starting gets its window in a few seconds.
  HWND target = nullptr;
  for (int wait = 0; wait < 150 && target == nullptr; wait++) {
    if (wait > 0) {
      ::Sleep(100);
    }
    ::EnumWindows(
        [](HWND hwnd, LPARAM found) -> BOOL {
          if (::GetPropW(hwnd, kTargetProperty) == nullptr) {
            return TRUE;
          }
          *reinterpret_cast<HWND*>(found) = hwnd;
          return FALSE;
        },
        reinterpret_cast<LPARAM>(&target));
  }
  if (target == nullptr) {
    return false;
  }

  std::wstring payload;
  for (const auto& file : files) {
    payload += file;
    payload.push_back(L'\0');
  }
  COPYDATASTRUCT data{};
  data.dwData = kFilesTag;
  data.cbData = static_cast<DWORD>(payload.size() * sizeof(wchar_t));
  data.lpData = payload.data();

  DWORD process = 0;
  ::GetWindowThreadProcessId(target, &process);
  ::AllowSetForegroundWindow(process);
  DWORD_PTR answer = 0;
  const LRESULT sent = ::SendMessageTimeoutW(
      target, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data),
      SMTO_ABORTIFHUNG | SMTO_BLOCK, 5000, &answer);
  return sent != 0 && answer == TRUE;
}
