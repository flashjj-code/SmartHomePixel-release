// SmartHomePixel M1 Windows GDExtension contract.
// Build this source with the Godot 4.8 godot-cpp headers and register the
// three functions below on the native class. No fake initializer is exported.
#include <windows.h>
#include <wincred.h>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/string.hpp>

using namespace godot;

class WinPlatform : public Object {
    GDCLASS(WinPlatform, Object);

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("atomic_replace_file", "target_path", "staging_path"), &WinPlatform::atomic_replace_file);
        ClassDB::bind_method(D_METHOD("credential_write", "target_name", "blob"), &WinPlatform::credential_write);
        ClassDB::bind_method(D_METHOD("credential_read", "target_name"), &WinPlatform::credential_read);
        ClassDB::bind_method(D_METHOD("credential_delete", "target_name"), &WinPlatform::credential_delete);
    }

public:
    bool atomic_replace_file(const String &target_path, const String &staging_path) const;
    bool credential_write(const String &target_name, const PackedByteArray &blob) const;
    PackedByteArray credential_read(const String &target_name) const;
    bool credential_delete(const String &target_name) const;
};

static void initialize_smart_home_pixel(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
    ClassDB::register_class<WinPlatform>();
}

static void uninitialize_smart_home_pixel(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
}

extern "C" GDExtensionBool GDE_EXPORT smart_home_pixel_extension_init(
    GDExtensionInterfaceGetProcAddress get_proc_address,
    GDExtensionClassLibraryPtr library,
    GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init_object(get_proc_address, library, initialization);
    init_object.register_initializer(initialize_smart_home_pixel);
    init_object.register_terminator(uninitialize_smart_home_pixel);
    init_object.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init_object.init();
}

extern "C" __declspec(dllexport) bool atomic_replace_file(const wchar_t *target, const wchar_t *staging) {
    HANDLE handle = CreateFileW(staging, GENERIC_WRITE, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_WRITE_THROUGH, nullptr);
    if (handle == INVALID_HANDLE_VALUE) return false;
    const bool flushed = FlushFileBuffers(handle) != 0;
    const bool closed = CloseHandle(handle) != 0;
    if (!flushed || !closed) return false;
    if (GetFileAttributesW(target) == INVALID_FILE_ATTRIBUTES) {
        return MoveFileExW(staging, target, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) != 0;
    }
    const DWORD delays[] = {50, 150, 300};
    for (DWORD delay : delays) {
        if (ReplaceFileW(target, staging, nullptr, REPLACEFILE_WRITE_THROUGH, nullptr, nullptr)) return true;
        Sleep(delay);
    }
    return false;
}

extern "C" __declspec(dllexport) bool credential_write(const wchar_t *target_name, const BYTE *blob, DWORD blob_size) {
    if (target_name == nullptr || blob == nullptr || blob_size == 0) return false;
    CREDENTIALW credential{};
    credential.Type = CRED_TYPE_GENERIC;
    credential.TargetName = const_cast<LPWSTR>(target_name);
    credential.CredentialBlobSize = blob_size;
    credential.CredentialBlob = const_cast<LPBYTE>(blob);
    credential.Persist = CRED_PERSIST_LOCAL_MACHINE;
    return CredWriteW(&credential, 0) != 0;
}

extern "C" __declspec(dllexport) bool credential_read(const wchar_t *target_name, BYTE **blob, DWORD *blob_size) {
    if (target_name == nullptr || blob == nullptr || blob_size == nullptr) return false;
    PCREDENTIALW credential = nullptr;
    if (!CredReadW(target_name, CRED_TYPE_GENERIC, 0, &credential)) return false;
    *blob = static_cast<BYTE *>(HeapAlloc(GetProcessHeap(), 0, credential->CredentialBlobSize));
    if (*blob == nullptr) {
        CredFree(credential);
        return false;
    }
    CopyMemory(*blob, credential->CredentialBlob, credential->CredentialBlobSize);
    *blob_size = credential->CredentialBlobSize;
    CredFree(credential);
    return true;
}

extern "C" __declspec(dllexport) bool credential_delete(const wchar_t *target_name) {
    if (target_name == nullptr) return false;
    return CredDeleteW(target_name, CRED_TYPE_GENERIC, 0) != 0;
}

bool WinPlatform::atomic_replace_file(const String &target_path, const String &staging_path) const {
    Char16String target_utf16 = target_path.utf16();
    Char16String staging_utf16 = staging_path.utf16();
    return ::atomic_replace_file(reinterpret_cast<const wchar_t *>(target_utf16.get_data()), reinterpret_cast<const wchar_t *>(staging_utf16.get_data()));
}

bool WinPlatform::credential_write(const String &target_name, const PackedByteArray &blob) const {
    Char16String target_utf16 = target_name.utf16();
    return ::credential_write(reinterpret_cast<const wchar_t *>(target_utf16.get_data()), blob.ptr(), static_cast<DWORD>(blob.size()));
}

PackedByteArray WinPlatform::credential_read(const String &target_name) const {
    Char16String target_utf16 = target_name.utf16();
    BYTE *blob = nullptr;
    DWORD blob_size = 0;
    PackedByteArray result;
    if (!::credential_read(reinterpret_cast<const wchar_t *>(target_utf16.get_data()), &blob, &blob_size)) return result;
    result.resize(blob_size);
    for (DWORD index = 0; index < blob_size; ++index) result.set(index, blob[index]);
    HeapFree(GetProcessHeap(), 0, blob);
    return result;
}

bool WinPlatform::credential_delete(const String &target_name) const {
    Char16String target_utf16 = target_name.utf16();
    return ::credential_delete(reinterpret_cast<const wchar_t *>(target_utf16.get_data()));
}
