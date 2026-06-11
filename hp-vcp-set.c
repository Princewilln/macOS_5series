/*
 * hp-vcp-set
 *
 * Minimal native macOS DDC/CI helper for sending a Set VCP Feature command.
 * Intended for HP 5 Series AI Noise Cancellation OFF deployment.
 */

#include <ApplicationServices/ApplicationServices.h>
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/graphics/IOGraphicsLib.h>
#include <IOKit/i2c/IOI2CInterface.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define HP_VCP_SET_VERSION "2026.06.10.6"

static void usage(const char *name) {
    fprintf(stderr,
            "Usage: %s [--version] [--all | --display N] --vcp 0xE8 --value 0x3300 [--timeout N] [--verbose]\n",
            name);
}

static void timeout_handler(int signal_number) {
    (void)signal_number;
    const char message[] = "hp-vcp-set timed out while waiting for macOS DDC/I2C.\n";
    write(STDERR_FILENO, message, sizeof(message) - 1);
    _exit(124);
}

static int parse_u32(const char *text, uint32_t *value) {
    char *end = NULL;
    unsigned long parsed = strtoul(text, &end, 0);

    if (end == text || *end != '\0' || parsed > 0xFFFFFFFFUL) {
        return 0;
    }

    *value = (uint32_t)parsed;
    return 1;
}

static uint8_t ddc_checksum(const uint8_t *message, size_t length) {
    uint8_t checksum = 0x6E;

    for (size_t i = 0; i < length; i++) {
        checksum ^= message[i];
    }

    return checksum;
}

static int send_vcp_on_bus(io_service_t framebuffer,
                           IOOptionBits bus,
                           uint8_t vcp,
                           uint16_t value,
                           int verbose) {
    io_service_t interface = IO_OBJECT_NULL;
    IOI2CConnectRef connect = NULL;
    IOReturn kr;
    uint8_t payload[7];
    IOI2CRequest request;

    kr = IOFBCopyI2CInterfaceForBus(framebuffer, bus, &interface);
    if (kr != kIOReturnSuccess || interface == IO_OBJECT_NULL) {
        if (verbose) {
            fprintf(stderr, "Bus %u: IOFBCopyI2CInterfaceForBus failed: 0x%08x.\n",
                    (unsigned int)bus,
                    kr);
        }
        return 0;
    }

    kr = IOI2CInterfaceOpen(interface, kNilOptions, &connect);
    IOObjectRelease(interface);
    if (kr != kIOReturnSuccess || connect == NULL) {
        if (verbose) {
            fprintf(stderr, "Bus %u: IOI2CInterfaceOpen failed: 0x%08x.\n",
                    (unsigned int)bus,
                    kr);
        }
        return 0;
    }

    payload[0] = 0x51;
    payload[1] = 0x84;
    payload[2] = 0x03;
    payload[3] = vcp;
    payload[4] = (uint8_t)((value >> 8) & 0xFF);
    payload[5] = (uint8_t)(value & 0xFF);
    payload[6] = ddc_checksum(payload, 6);

    memset(&request, 0, sizeof(request));
    request.sendAddress = 0x6E;
    request.sendTransactionType = kIOI2CSimpleTransactionType;
    request.sendBuffer = (vm_address_t)payload;
    request.sendBytes = sizeof(payload);
    request.replyTransactionType = kIOI2CNoTransactionType;

    kr = IOI2CSendRequest(connect, kNilOptions, &request);
    IOI2CInterfaceClose(connect, kNilOptions);

    if (kr == kIOReturnSuccess && request.result == kIOReturnSuccess) {
        if (verbose) {
            fprintf(stderr, "Bus %u: VCP write succeeded.\n", (unsigned int)bus);
        }
        return 1;
    }

    if (verbose) {
        fprintf(stderr,
                "Bus %u: IOI2CSendRequest failed. kr=0x%08x request.result=0x%08x.\n",
                (unsigned int)bus,
                kr,
                request.result);
    }
    return 0;
}

static int send_vcp_to_framebuffer(io_service_t framebuffer,
                                   uint32_t framebuffer_index,
                                   uint8_t vcp,
                                   uint16_t value,
                                   int verbose) {
    IOItemCount bus_count = 0;
    IOReturn kr;
    int successes = 0;

    if (framebuffer == IO_OBJECT_NULL) {
        if (verbose) {
            fprintf(stderr, "Framebuffer index %u: no IO service.\n", framebuffer_index);
        }
        return 0;
    }

    kr = IOFBGetI2CInterfaceCount(framebuffer, &bus_count);
    if (kr != kIOReturnSuccess || bus_count == 0) {
        if (verbose) {
            fprintf(stderr,
                    "Framebuffer index %u: IOFBGetI2CInterfaceCount failed or returned no buses. kr=0x%08x buses=%u.\n",
                    framebuffer_index,
                    kr,
                    bus_count);
        }
        return 0;
    }

    if (verbose) {
        fprintf(stderr, "Framebuffer index %u: I2C bus count=%u.\n", framebuffer_index, bus_count);
    }

    for (IOOptionBits bus = 0; bus < bus_count; bus++) {
        for (int attempt = 0; attempt < 3; attempt++) {
            if (verbose) {
                fprintf(stderr,
                        "Framebuffer index %u: trying bus %u attempt %d.\n",
                        framebuffer_index,
                        (unsigned int)bus,
                        attempt + 1);
            }

            if (send_vcp_on_bus(framebuffer, bus, vcp, value, verbose)) {
                successes++;
                break;
            }

            usleep(100000);
        }
    }

    return successes;
}

static int framebuffer_already_added(const uint64_t *entry_ids,
                                     uint32_t framebuffer_count,
                                     uint64_t entry_id) {
    for (uint32_t i = 0; i < framebuffer_count; i++) {
        if (entry_ids[i] == entry_id) {
            return 1;
        }
    }

    return 0;
}

static void append_matching_framebuffers(CFMutableDictionaryRef matching,
                                         const char *label,
                                         io_service_t *framebuffers,
                                         uint64_t *entry_ids,
                                         uint32_t capacity,
                                         uint32_t *framebuffer_count,
                                         int verbose) {
    io_iterator_t iterator = IO_OBJECT_NULL;
    io_service_t service = IO_OBJECT_NULL;
    uint64_t entry_id = 0;
    kern_return_t kr;

    if (matching == NULL) {
        return;
    }

    kr = IOServiceGetMatchingServices(kIOMasterPortDefault, matching, &iterator);
    if (kr != KERN_SUCCESS) {
        if (verbose) {
            fprintf(stderr, "IOServiceGetMatchingServices(%s) failed: 0x%08x.\n", label, kr);
        }
        return;
    }

    if (iterator == IO_OBJECT_NULL) {
        if (verbose) {
            fprintf(stderr, "IOServiceGetMatchingServices(%s) returned no iterator.\n", label);
        }
        return;
    }

    while ((service = IOIteratorNext(iterator)) != IO_OBJECT_NULL) {
        entry_id = 0;
        IORegistryEntryGetRegistryEntryID(service, &entry_id);
        if (entry_id != 0 && framebuffer_already_added(entry_ids, *framebuffer_count, entry_id)) {
            IOObjectRelease(service);
            continue;
        }

        if (*framebuffer_count < capacity) {
            framebuffers[*framebuffer_count] = service;
            entry_ids[*framebuffer_count] = entry_id;
            *framebuffer_count += 1;
        } else {
            IOObjectRelease(service);
        }
    }

    IOObjectRelease(iterator);
}

static void append_coregraphics_framebuffers(io_service_t *framebuffers,
                                             uint64_t *entry_ids,
                                             uint32_t capacity,
                                             uint32_t *framebuffer_count,
                                             int verbose) {
    CGDirectDisplayID displays[64];
    uint32_t display_count = 0;
    CGError error;
    io_service_t service;
    uint64_t entry_id;

    error = CGGetOnlineDisplayList(64, displays, &display_count);
    if (error != kCGErrorSuccess || display_count == 0) {
        if (verbose) {
            fprintf(stderr,
                    "CGGetOnlineDisplayList returned no displays. error=%d count=%u.\n",
                    error,
                    display_count);
        }
        return;
    }

    if (verbose) {
        fprintf(stderr, "CoreGraphics online displays: %u.\n", display_count);
    }

    for (uint32_t i = 0; i < display_count; i++) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        service = CGDisplayIOServicePort(displays[i]);
#pragma clang diagnostic pop
        if (service == IO_OBJECT_NULL) {
            continue;
        }

        entry_id = 0;
        IORegistryEntryGetRegistryEntryID(service, &entry_id);
        if (entry_id != 0 && framebuffer_already_added(entry_ids, *framebuffer_count, entry_id)) {
            continue;
        }

        if (*framebuffer_count < capacity) {
            IOObjectRetain(service);
            framebuffers[*framebuffer_count] = service;
            entry_ids[*framebuffer_count] = entry_id;
            *framebuffer_count += 1;
        }
    }
}

static int copy_framebuffer_list(io_service_t *framebuffers,
                                 uint32_t capacity,
                                 uint32_t *framebuffer_count,
                                 int verbose) {
    uint64_t entry_ids[64];

    memset(entry_ids, 0, sizeof(entry_ids));
    *framebuffer_count = 0;

    append_coregraphics_framebuffers(framebuffers,
                                     entry_ids,
                                     capacity,
                                     framebuffer_count,
                                     verbose);
    append_matching_framebuffers(IOServiceMatching("IOFramebuffer"),
                                 "IOFramebuffer",
                                 framebuffers,
                                 entry_ids,
                                 capacity,
                                 framebuffer_count,
                                 verbose);
    append_matching_framebuffers(IOServiceNameMatching("IOFB"),
                                 "IOFB",
                                 framebuffers,
                                 entry_ids,
                                 capacity,
                                 framebuffer_count,
                                 verbose);
    append_matching_framebuffers(IOServiceMatching("IOMobileFramebuffer"),
                                 "IOMobileFramebuffer",
                                 framebuffers,
                                 entry_ids,
                                 capacity,
                                 framebuffer_count,
                                 verbose);
    append_matching_framebuffers(IOServiceMatching("IOMobileFramebufferAP"),
                                 "IOMobileFramebufferAP",
                                 framebuffers,
                                 entry_ids,
                                 capacity,
                                 framebuffer_count,
                                 verbose);

    return *framebuffer_count > 0;
}

int main(int argc, char **argv) {
    uint32_t display_index = 0;
    uint32_t vcp = 0;
    uint32_t value = 0;
    uint32_t timeout_seconds = 12;
    int use_all = 0;
    int saw_display = 0;
    int verbose = 0;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--version") == 0) {
            printf("hp-vcp-set %s\n", HP_VCP_SET_VERSION);
            return 0;
        } else if (strcmp(argv[i], "--all") == 0) {
            use_all = 1;
        } else if (strcmp(argv[i], "--display") == 0 && i + 1 < argc) {
            if (!parse_u32(argv[++i], &display_index) || display_index == 0) {
                usage(argv[0]);
                return 2;
            }
            saw_display = 1;
        } else if (strcmp(argv[i], "--vcp") == 0 && i + 1 < argc) {
            if (!parse_u32(argv[++i], &vcp) || vcp > 0xFF) {
                usage(argv[0]);
                return 2;
            }
        } else if (strcmp(argv[i], "--value") == 0 && i + 1 < argc) {
            if (!parse_u32(argv[++i], &value) || value > 0xFFFF) {
                usage(argv[0]);
                return 2;
            }
        } else if (strcmp(argv[i], "--timeout") == 0 && i + 1 < argc) {
            if (!parse_u32(argv[++i], &timeout_seconds) || timeout_seconds == 0 || timeout_seconds > 300) {
                usage(argv[0]);
                return 2;
            }
        } else if (strcmp(argv[i], "--verbose") == 0) {
            verbose = 1;
        } else {
            usage(argv[0]);
            return 2;
        }
    }

    if ((!use_all && !saw_display) || vcp == 0 || value > 0xFFFF) {
        usage(argv[0]);
        return 2;
    }

    signal(SIGALRM, timeout_handler);
    alarm(timeout_seconds);

    io_service_t framebuffers[64];
    uint32_t framebuffer_count = 0;

    memset(framebuffers, 0, sizeof(framebuffers));
    if (!copy_framebuffer_list(framebuffers, 64, &framebuffer_count, verbose)) {
        fprintf(stderr, "No IOFramebuffer services found.\n");
        return 1;
    }

    if (verbose) {
        fprintf(stderr, "IOFramebuffer services: %u.\n", framebuffer_count);
    }

    int successes = 0;

    if (use_all) {
        for (uint32_t i = 0; i < framebuffer_count; i++) {
            if (verbose) {
                fprintf(stderr,
                        "Framebuffer index %u: attempting VCP write.\n",
                        i + 1);
            }
            successes += send_vcp_to_framebuffer(framebuffers[i],
                                                 i + 1,
                                                 (uint8_t)vcp,
                                                 (uint16_t)value,
                                                 verbose);
        }
    } else {
        if (display_index > framebuffer_count) {
            fprintf(stderr, "Display index %u is not available. IOFramebuffer services: %u.\n",
                    display_index,
                    framebuffer_count);
        } else {
            if (verbose) {
                fprintf(stderr,
                        "Framebuffer index %u: attempting VCP write.\n",
                        display_index);
            }
            successes += send_vcp_to_framebuffer(framebuffers[display_index - 1],
                                                 display_index,
                                                 (uint8_t)vcp,
                                                 (uint16_t)value,
                                                 verbose);
        }
    }

    for (uint32_t i = 0; i < framebuffer_count; i++) {
        IOObjectRelease(framebuffers[i]);
    }

    if (successes > 0) {
        alarm(0);
        printf("Set VCP 0x%02X to 0x%04X. Successful I2C writes: %d.\n",
               vcp,
               value,
               successes);
        return 0;
    }

    alarm(0);
    fprintf(stderr,
            "No successful DDC/CI writes. The monitor, Mac GPU, cable, dock, or adapter may not expose DDC/CI.\n");
    return 1;
}
