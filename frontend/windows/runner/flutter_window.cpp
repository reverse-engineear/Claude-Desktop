#include "flutter_window.h"

#include <shobjidl.h>
#include <wrl/client.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

using Microsoft::WRL::ComPtr;

namespace {

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return std::wstring();
  int size = MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                                 static_cast<int>(input.size()), nullptr, 0);
  if (size <= 0) return std::wstring();
  std::wstring output(static_cast<size_t>(size), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, input.c_str(),
                      static_cast<int>(input.size()), output.data(), size);
  return output;
}

std::string WideToUtf8(const wchar_t* input) {
  if (!input) return std::string();
  int size = WideCharToMultiByte(CP_UTF8, 0, input, -1, nullptr, 0, nullptr,
                                 nullptr);
  if (size <= 1) return std::string();
  std::string output(static_cast<size_t>(size - 1), '\0');
  WideCharToMultiByte(CP_UTF8, 0, input, -1, output.data(), size - 1, nullptr,
                      nullptr);
  return output;
}

std::string MapString(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::string();
  if (const auto* value = std::get_if<std::string>(&it->second)) {
    return *value;
  }
  return std::string();
}

// Returns 0 on selection, 1 on cancel, 2 on error.
int PickNativePath(
    HWND owner, bool pick_folder, const std::string& title_utf8,
    const std::string& initial_utf8,
    const std::vector<std::pair<std::string, std::string>>& filters,
    std::string* out_path, std::string* out_error) {
  *out_path = std::string();
  out_error->clear();

  HRESULT co_hr =
      CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  bool should_uninitialize = SUCCEEDED(co_hr);
  if (FAILED(co_hr) && co_hr != RPC_E_CHANGED_MODE) {
    *out_error = "Could not initialize Windows file dialogs.";
    return 2;
  }

  int status = 2;
  {
    ComPtr<IFileOpenDialog> dialog;
    HRESULT hr = CoCreateInstance(CLSID_FileOpenDialog, nullptr,
                                  CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
    if (FAILED(hr) || !dialog) {
      *out_error = "Could not open the Windows file dialog.";
      if (should_uninitialize) CoUninitialize();
      return 2;
    }

    DWORD options = 0;
    if (SUCCEEDED(dialog->GetOptions(&options))) {
      options |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST;
      if (pick_folder) {
        options |= FOS_PICKFOLDERS;
      } else {
        options |= FOS_FILEMUSTEXIST;
      }
      dialog->SetOptions(options);
    }

    std::wstring title = Utf8ToWide(title_utf8);
    if (!title.empty()) dialog->SetTitle(title.c_str());

    std::wstring initial = Utf8ToWide(initial_utf8);
    if (!initial.empty()) {
      ComPtr<IShellItem> folder;
      if (SUCCEEDED(SHCreateItemFromParsingName(
              initial.c_str(), nullptr, IID_PPV_ARGS(&folder))) &&
          folder) {
        dialog->SetFolder(folder.Get());
      }
    }

    std::vector<std::wstring> labels;
    std::vector<std::wstring> patterns;
    std::vector<COMDLG_FILTERSPEC> specs;
    if (!pick_folder && !filters.empty()) {
      labels.reserve(filters.size());
      patterns.reserve(filters.size());
      specs.reserve(filters.size());
      for (const auto& filter : filters) {
        std::wstring label = Utf8ToWide(filter.first);
        std::wstring pattern = Utf8ToWide(filter.second);
        for (auto& ch : pattern) {
          if (ch == L';') ch = L'\0';
        }
        // COMDLG_FILTERSPEC patterns are double-null terminated.
        pattern.push_back(L'\0');
        labels.push_back(std::move(label));
        patterns.push_back(std::move(pattern));
      }
      for (size_t i = 0; i < labels.size(); ++i) {
        specs.push_back({labels[i].c_str(), patterns[i].c_str()});
      }
      dialog->SetFileTypes(static_cast<UINT>(specs.size()), specs.data());
      dialog->SetFileTypeIndex(1);
    }

    if (owner) {
      if (IsIconic(owner)) ShowWindow(owner, SW_RESTORE);
      SetForegroundWindow(owner);
    }

    hr = dialog->Show(owner);
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      status = 1;
    } else if (FAILED(hr)) {
      *out_error = "The Windows file dialog could not be shown.";
      status = 2;
    } else {
      ComPtr<IShellItem> item;
      hr = dialog->GetResult(&item);
      if (FAILED(hr) || !item) {
        *out_error = "No item was selected.";
        status = 2;
      } else {
        PWSTR path = nullptr;
        hr = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
        if (FAILED(hr) || !path) {
          *out_error = "Could not read the selected path.";
          status = 2;
        } else {
          *out_path = WideToUtf8(path);
          CoTaskMemFree(path);
          status = 0;
        }
      }
    }
  }

  if (should_uninitialize) CoUninitialize();
  return status;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  native_dialogs_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "claude_desktop_clone/native_dialogs",
          &flutter::StandardMethodCodec::GetInstance());
  native_dialogs_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) { HandleNativeDialogCall(call, std::move(result)); });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  native_dialogs_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  Win32Window::OnDestroy();
}

void FlutterWindow::HandleNativeDialogCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method != "pickFile" && method != "pickFolder") {
    result->NotImplemented();
    return;
  }

  const bool pick_folder = method == "pickFolder";
  std::string title;
  std::string initial_path;
  std::vector<std::pair<std::string, std::string>> filters;

  if (const auto* args =
          std::get_if<flutter::EncodableMap>(call.arguments())) {
    title = MapString(*args, "title");
    initial_path = MapString(*args, "initialPath");
    auto filters_it = args->find(flutter::EncodableValue("filters"));
    if (filters_it != args->end()) {
      if (const auto* list =
              std::get_if<flutter::EncodableList>(&filters_it->second)) {
        for (const auto& value : *list) {
          if (const auto* spec = std::get_if<std::string>(&value)) {
            const size_t sep = spec->find('|');
            if (sep != std::string::npos) {
              filters.emplace_back(spec->substr(0, sep),
                                   spec->substr(sep + 1));
            }
          }
        }
      }
    }
  }

  std::string path;
  std::string error;
  const int status = PickNativePath(GetHandle(), pick_folder, title,
                                    initial_path, filters, &path, &error);
  if (status == 2) {
    result->Error("picker_error", error);
  } else if (status == 1) {
    result->Success(flutter::EncodableValue());
  } else {
    result->Success(flutter::EncodableValue(path));
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
