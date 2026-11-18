#include "smc.h"

#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <pthread.h>
#include <string.h>

// Layout of the AppleSMC "YPC event" parameter block (80 bytes).
typedef struct {
    char major, minor, build, reserved;
    uint16_t release;
} SMCVersion;

typedef struct {
    uint16_t version, length;
    uint32_t cpuPLimit, gpuPLimit, memPLimit;
} SMCPLimitData;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    char dataAttributes;
} SMCKeyInfoData;

typedef struct {
    uint32_t key;
    SMCVersion vers;
    SMCPLimitData pLimitData;
    SMCKeyInfoData keyInfo;
    char result;
    char status;
    char data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCParamStruct;

_Static_assert(sizeof(SMCParamStruct) == 80, "SMCParamStruct must be 80 bytes");

enum {
    kSMCHandleYPCEvent = 2,
    kSMCReadKey = 5,
    kSMCWriteKey = 6,
    kSMCGetKeyInfo = 9,
};

static io_connect_t g_conn = 0;
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;

static uint32_t fourcc(const char *k) {
    if (!k || strlen(k) != 4) return 0;
    return ((uint32_t)(uint8_t)k[0] << 24) | ((uint32_t)(uint8_t)k[1] << 16) |
           ((uint32_t)(uint8_t)k[2] << 8) | (uint32_t)(uint8_t)k[3];
}

static int open_locked(void) {
    if (g_conn) return 0;
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!svc) return -1;
    kern_return_t kr = IOServiceOpen(svc, mach_task_self(), 0, &g_conn);
    IOObjectRelease(svc);
    if (kr != KERN_SUCCESS) { g_conn = 0; return (int)kr; }
    return 0;
}

int dp_smc_open(void) {
    pthread_mutex_lock(&g_lock);
    int r = open_locked();
    pthread_mutex_unlock(&g_lock);
    return r;
}

void dp_smc_close(void) {
    pthread_mutex_lock(&g_lock);
    if (g_conn) { IOServiceClose(g_conn); g_conn = 0; }
    pthread_mutex_unlock(&g_lock);
}

static int call_locked(SMCParamStruct *in, SMCParamStruct *out) {
    int r = open_locked();
    if (r) return r;
    size_t outSize = sizeof(SMCParamStruct);
    kern_return_t kr = IOConnectCallStructMethod(g_conn, kSMCHandleYPCEvent, in, sizeof(SMCParamStruct), out, &outSize);
    if (kr != KERN_SUCCESS) return (int)kr;
    if (out->result != 0) return (int)(uint8_t)out->result; // 0x84 = key not found
    return 0;
}

static int key_info_locked(uint32_t key, SMCKeyInfoData *info) {
    SMCParamStruct in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = key;
    in.data8 = kSMCGetKeyInfo;
    int r = call_locked(&in, &out);
    if (r) return r;
    *info = out.keyInfo;
    return 0;
}

int dp_smc_key_info(const char *key, DPSMCKeyInfo *info) {
    uint32_t k = fourcc(key);
    if (!k) return -2;
    pthread_mutex_lock(&g_lock);
    SMCKeyInfoData ki;
    int r = key_info_locked(k, &ki);
    pthread_mutex_unlock(&g_lock);
    if (r) return r;
    if (info) {
        info->size = ki.dataSize;
        info->type = ki.dataType;
        info->attributes = (uint8_t)ki.dataAttributes;
    }
    return 0;
}

int dp_smc_read(const char *key, uint8_t *buf, uint32_t *len, uint32_t *type) {
    uint32_t k = fourcc(key);
    if (!k || !buf) return -2;
    pthread_mutex_lock(&g_lock);
    SMCKeyInfoData ki;
    int r = key_info_locked(k, &ki);
    if (r) { pthread_mutex_unlock(&g_lock); return r; }
    if (ki.dataSize > 32) { pthread_mutex_unlock(&g_lock); return -3; }

    SMCParamStruct in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = k;
    in.keyInfo.dataSize = ki.dataSize;
    in.data8 = kSMCReadKey;
    r = call_locked(&in, &out);
    pthread_mutex_unlock(&g_lock);
    if (r) return r;
    memcpy(buf, out.bytes, ki.dataSize);
    if (len) *len = ki.dataSize;
    if (type) *type = ki.dataType;
    return 0;
}

int dp_smc_key_count(void) {
    uint8_t buf[32];
    uint32_t len = 0;
    if (dp_smc_read("#KEY", buf, &len, NULL) != 0 || len < 4) return -1;
    return (int)(((uint32_t)buf[0] << 24) | ((uint32_t)buf[1] << 16) | ((uint32_t)buf[2] << 8) | buf[3]);
}

int dp_smc_key_at(uint32_t index, char out[5]) {
    SMCParamStruct in, out_;
    memset(&in, 0, sizeof in);
    memset(&out_, 0, sizeof out_);
    in.data8 = 8; // kSMCGetKeyFromIndex
    in.data32 = index;
    pthread_mutex_lock(&g_lock);
    int r = call_locked(&in, &out_);
    pthread_mutex_unlock(&g_lock);
    if (r) return r;
    out[0] = (char)(out_.key >> 24); out[1] = (char)(out_.key >> 16);
    out[2] = (char)(out_.key >> 8);  out[3] = (char)out_.key; out[4] = 0;
    return 0;
}

int dp_smc_write(const char *key, const uint8_t *buf, uint32_t len) {
    uint32_t k = fourcc(key);
    if (!k || !buf || len == 0 || len > 32) return -2;
    pthread_mutex_lock(&g_lock);
    SMCKeyInfoData ki;
    int r = key_info_locked(k, &ki);
    if (r) { pthread_mutex_unlock(&g_lock); return r; }
    if (ki.dataSize != len) { pthread_mutex_unlock(&g_lock); return -4; }

    SMCParamStruct in, out;
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    in.key = k;
    in.data8 = kSMCWriteKey;
    in.keyInfo.dataSize = len;
    memcpy(in.bytes, buf, len);
    r = call_locked(&in, &out);
    pthread_mutex_unlock(&g_lock);
    return r;
}
