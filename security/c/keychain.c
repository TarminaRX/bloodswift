/* Keychain generic passwords. In C because the SecItem dictionary keys are global variables,
   which a Blood `extern service` cannot import. */
#include <Security/Security.h>
#include <string.h>

static CFStringRef string(const uint8_t *bytes, size_t len) {
    return CFStringCreateWithBytes(NULL, bytes ? bytes : (const uint8_t *)"", len, kCFStringEncodingUTF8, false);
}

/* The one generic password named by `service` and `account`. */
static CFMutableDictionaryRef query(const uint8_t *service, size_t service_len,
                                    const uint8_t *account, size_t account_len) {
    CFStringRef s = string(service, service_len);
    CFStringRef a = string(account, account_len);
    CFMutableDictionaryRef q = NULL;
    if (s && a) {
        q = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionarySetValue(q, kSecClass, kSecClassGenericPassword);
        CFDictionarySetValue(q, kSecAttrService, s);
        CFDictionarySetValue(q, kSecAttrAccount, a);
    }
    if (s) CFRelease(s);
    if (a) CFRelease(a);
    return q;
}

int32_t bloodswift_keychain_set(const uint8_t *service, size_t service_len,
                                const uint8_t *account, size_t account_len,
                                const uint8_t *secret, size_t secret_len) {
    CFMutableDictionaryRef q = query(service, service_len, account, account_len);
    if (!q) return errSecParam;
    CFDataRef data = CFDataCreate(NULL, secret, secret_len);
    CFDictionarySetValue(q, kSecValueData, data);
    OSStatus status = SecItemAdd(q, NULL);
    if (status == errSecDuplicateItem) {
        CFDictionaryRemoveValue(q, kSecValueData);
        if (secret_len > 0) {
            const void *key = kSecValueData, *value = data;
            CFDictionaryRef change = CFDictionaryCreate(NULL, &key, &value, 1,
                &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
            status = SecItemUpdate(q, change);
            CFRelease(change);
        } else {
            /* An update to empty data reports success and keeps the old secret. */
            status = SecItemDelete(q);
            CFDictionarySetValue(q, kSecValueData, data);
            if (status == errSecSuccess) status = SecItemAdd(q, NULL);
        }
    }
    CFRelease(data);
    CFRelease(q);
    return status;
}

/* `*len` is the secret's size. It is copied into `out` only if it fits. */
int32_t bloodswift_keychain_get(const uint8_t *service, size_t service_len,
                                const uint8_t *account, size_t account_len,
                                uint8_t *out, size_t out_cap, uint64_t *len) {
    CFMutableDictionaryRef q = query(service, service_len, account, account_len);
    if (!q) return errSecParam;
    CFDictionarySetValue(q, kSecReturnData, kCFBooleanTrue);
    CFDictionarySetValue(q, kSecMatchLimit, kSecMatchLimitOne);
    CFTypeRef found = NULL;
    OSStatus status = SecItemCopyMatching(q, &found);
    CFRelease(q);
    *len = 0;
    if (found) {
        *len = CFDataGetLength(found);
        if (*len > 0 && *len <= out_cap) memcpy(out, CFDataGetBytePtr(found), *len);
        CFRelease(found);
    }
    return status;
}

int32_t bloodswift_keychain_delete(const uint8_t *service, size_t service_len,
                                   const uint8_t *account, size_t account_len) {
    CFMutableDictionaryRef q = query(service, service_len, account, account_len);
    if (!q) return errSecParam;
    OSStatus status = SecItemDelete(q);
    CFRelease(q);
    return status;
}
