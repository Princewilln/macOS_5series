@import CoreFoundation;
@import Darwin;
@import IOKit;

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef CFTypeRef IOAVServiceRef;

extern IOAVServiceRef IOAVServiceCreate(CFAllocatorRef allocator);
extern IOAVServiceRef IOAVServiceCreateWithService(CFAllocatorRef allocator, io_service_t service);
extern IOReturn IOAVServiceWriteI2C(IOAVServiceRef service,
                                    uint32_t chipAddress,
                                    uint32_t dataAddress,
                                    void *inputBuffer,
                                    uint32_t inputBufferSize);

#define DDC_CHIP_ADDRESS 0x37
#define DDC_SOURCE_ADDRESS 0x51
#define DDC_WAIT_US 50000

static int parse_hex_or_dec(const char *text, unsigned int max, unsigned int *out) {
    char *end = NULL;
    unsigned long value = strtoul(text, &end, 0);
    if (text[0] == '\0' || end == NULL || *end != '\0' || value > max) {
        return 0;
    }
    *out = (unsigned int)value;
    return 1;
}

static void build_set_vcp_packet(uint8_t vcp, uint16_t value, uint8_t packet[6]) {
    packet[0] = 0x84;
    packet[1] = 0x03;
    packet[2] = vcp;
    packet[3] = (uint8_t)(value >> 8);
    packet[4] = (uint8_t)(value & 0xff);
    packet[5] = 0x6e ^ DDC_SOURCE_ADDRESS ^ packet[0] ^ packet[1] ^ packet[2] ^ packet[3] ^ packet[4];
}

static int is_external_av_service(io_service_t service) {
    CFTypeRef location = IORegistryEntryCreateCFProperty(service, CFSTR("Location"), kCFAllocatorDefault, 0);
    if (location == NULL) {
        return 0;
    }

    int is_external = CFGetTypeID(location) == CFStringGetTypeID() &&
                      CFStringCompare((CFStringRef)location, CFSTR("External"), 0) == kCFCompareEqualTo;
    CFRelease(location);
    return is_external;
}

static int write_packet(IOAVServiceRef av_service, const char *label, const uint8_t packet[6], int repeats, int verbose) {
    int successful_writes = 0;

    for (int i = 0; i < repeats; i++) {
        usleep(DDC_WAIT_US);
        uint8_t mutable_packet[6];
        memcpy(mutable_packet, packet, sizeof(mutable_packet));

        IOReturn ret = IOAVServiceWriteI2C(av_service,
                                           DDC_CHIP_ADDRESS,
                                           DDC_SOURCE_ADDRESS,
                                           mutable_packet,
                                           (uint32_t)sizeof(mutable_packet));
        if (verbose) {
            fprintf(stderr,
                    "%s write %d/%d: ret=0x%08x data=%02x %02x %02x %02x %02x %02x\n",
                    label,
                    i + 1,
                    repeats,
                    ret,
                    packet[0],
                    packet[1],
                    packet[2],
                    packet[3],
                    packet[4],
                    packet[5]);
        }

        if (ret == kIOReturnSuccess) {
            successful_writes++;
        }
    }

    return successful_writes;
}

static int try_default_service(const uint8_t packet[6], int repeats, int verbose) {
    IOAVServiceRef av_service = IOAVServiceCreate(kCFAllocatorDefault);
    if (av_service == NULL) {
        if (verbose) {
            fprintf(stderr, "Default IOAVServiceCreate returned NULL.\n");
        }
        return 0;
    }

    int count = write_packet(av_service, "default IOAVService", packet, repeats, verbose);
    CFRelease(av_service);
    return count;
}

static int try_external_proxy_services(const uint8_t packet[6], int repeats, int verbose) {
    CFMutableDictionaryRef match = IOServiceMatching("DCPAVServiceProxy");
    if (match == NULL) {
        fprintf(stderr, "Could not create DCPAVServiceProxy match dictionary.\n");
        return 0;
    }

    io_iterator_t iterator = IO_OBJECT_NULL;
    kern_return_t kr = IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator);
    if (kr != KERN_SUCCESS) {
        fprintf(stderr, "Could not enumerate DCPAVServiceProxy services: 0x%08x.\n", kr);
        return 0;
    }

    int total_success = 0;
    int external_count = 0;
    io_service_t service = IO_OBJECT_NULL;

    while ((service = IOIteratorNext(iterator)) != IO_OBJECT_NULL) {
        if (!is_external_av_service(service)) {
            IOObjectRelease(service);
            continue;
        }

        external_count++;
        IOAVServiceRef av_service = IOAVServiceCreateWithService(kCFAllocatorDefault, service);
        if (av_service == NULL) {
            if (verbose) {
                fprintf(stderr, "External DCPAVServiceProxy #%d could not create IOAVService.\n", external_count);
            }
            IOObjectRelease(service);
            continue;
        }

        char label[80];
        snprintf(label, sizeof(label), "external DCPAVServiceProxy #%d", external_count);
        total_success += write_packet(av_service, label, packet, repeats, verbose);
        CFRelease(av_service);
        IOObjectRelease(service);
    }

    IOObjectRelease(iterator);

    if (verbose && external_count == 0) {
        fprintf(stderr, "No External DCPAVServiceProxy services found.\n");
    }

    return total_success;
}

int main(int argc, char **argv) {
    unsigned int vcp = 0xe8;
    unsigned int value = 0x3300;
    int repeats = 4;
    int verbose = 0;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--vcp") == 0 && i + 1 < argc) {
            if (!parse_hex_or_dec(argv[++i], 0xff, &vcp)) {
                fprintf(stderr, "Invalid --vcp value.\n");
                return EXIT_FAILURE;
            }
        } else if (strcmp(argv[i], "--value") == 0 && i + 1 < argc) {
            if (!parse_hex_or_dec(argv[++i], 0xffff, &value)) {
                fprintf(stderr, "Invalid --value value.\n");
                return EXIT_FAILURE;
            }
        } else if (strcmp(argv[i], "--repeats") == 0 && i + 1 < argc) {
            unsigned int parsed = 0;
            if (!parse_hex_or_dec(argv[++i], 100, &parsed) || parsed == 0) {
                fprintf(stderr, "Invalid --repeats value.\n");
                return EXIT_FAILURE;
            }
            repeats = (int)parsed;
        } else if (strcmp(argv[i], "--verbose") == 0 || strcmp(argv[i], "-v") == 0) {
            verbose = 1;
        } else if (strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0) {
            printf("Usage: %s [--vcp 0xE8] [--value 0x3300] [--repeats 4] [--verbose]\n", argv[0]);
            return EXIT_SUCCESS;
        } else {
            fprintf(stderr, "Unknown argument: %s\n", argv[i]);
            return EXIT_FAILURE;
        }
    }

    uint8_t packet[6] = {0};
    build_set_vcp_packet((uint8_t)vcp, (uint16_t)value, packet);

    int successes = 0;
    successes += try_external_proxy_services(packet, repeats, verbose);
    if (successes == 0) {
        successes += try_default_service(packet, repeats, verbose);
    }

    if (successes == 0) {
        fprintf(stderr, "No successful Apple Silicon DDC writes for VCP 0x%02x value 0x%04x.\n", vcp, value);
        return EXIT_FAILURE;
    }

    printf("Set VCP 0x%02x to 0x%04x. Successful Apple Silicon DDC writes: %d.\n", vcp, value, successes);
    return EXIT_SUCCESS;
}
