// One systemd socket connection owns one fixed, battery-only UHID device.
// The desktop app never receives the UHID descriptor or supplies HID reports.
#define _GNU_SOURCE
#include <errno.h>
#include <linux/uhid.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

// Use the stable libsystemd ABI without requiring the development headers.
extern int sd_uid_is_on_seat(uid_t uid, int require_active, const char *seat);

static int emit(int fd, const struct uhid_event *event) {
    return write(fd, event, sizeof *event) == sizeof *event ? 0 : -1;
}

static int create_keyboard(int fd) {
    // udev uses the keyboard usage range for ID_INPUT_KEYBOARD. The first
    // byte is always zero (no keys). Only the battery byte ever changes.
    static const uint8_t descriptor[] = {
        0x05,1, 0x09,6, 0xa1,1,
        0x05,7, 0x19,0, 0x29,0xe7, 0x15,0, 0x25,0xe7, 0x75,8, 0x95,1, 0x81,0,
        0x05,6, 0x09,0x20, 0x15,0, 0x25,100, 0x75,8, 0x95,1, 0x81,2, 0xc0
    };
    struct uhid_event event = {.type = UHID_CREATE2};
    struct uhid_create2_req *request = &event.u.create2;
    strcpy((char *)request->name, "AULA F75 Max");
    strcpy((char *)request->uniq, "aula-f75-max-24g");
    request->bus = BUS_USB;
    request->vendor = 0xffff;
    request->product = 0xf075;
    request->rd_size = sizeof descriptor;
    memcpy(request->rd_data, descriptor, sizeof descriptor);
    return emit(fd, &event);
}

static int publish(int fd, uint8_t level) {
    struct uhid_event event = {.type = UHID_INPUT2};
    event.u.input2.size = 2;
    event.u.input2.data[1] = level;
    return emit(fd, &event);
}

static int handle_request(int fd, uint8_t level) {
    struct uhid_event event = {0};
    if (read(fd, &event, sizeof event) < (ssize_t)sizeof event.type) return -1;
    if (event.type == UHID_START || event.type == UHID_OPEN) return publish(fd, level);
    if (event.type == UHID_GET_REPORT) {
        struct uhid_event reply = {.type = UHID_GET_REPORT_REPLY};
        reply.u.get_report_reply.id = event.u.get_report.id;
        reply.u.get_report_reply.size = 2;
        reply.u.get_report_reply.data[1] = level;
        return emit(fd, &reply);
    }
    return 0;
}

static int serve(int client, int hid) {
    struct pollfd inputs[] = {{client, POLLIN, 0}, {hid, POLLIN, 0}};
    uint8_t level = 0;
    int created = 0;
    int initial_refresh = 0;
    for (;;) {
        int timeout = !created ? 5000 : initial_refresh ? 5 : -1;
        int ready = poll(inputs, 2, timeout);
        // UHID_START can arrive before hid-input finishes registering the
        // power supply. Repeat briefly during registration so UPower sees capacity.
        if (!ready && initial_refresh) {
            initial_refresh--;
            if (publish(hid, level)) return -1;
            continue;
        }
        if (ready < 0 && errno == EINTR) continue;
        if (ready <= 0) return ready;
        if (inputs[0].revents) {
            uint8_t next;
            if (read(client, &next, 1) != 1 || next > 100) return 0;
            if (!created) {
                if (create_keyboard(hid)) return -1;
                created = 1;
                initial_refresh = 10;
            }
            if (publish(hid, next)) return -1;
            level = next;
        }
        if (inputs[1].revents && handle_request(hid, level)) return -1;
    }
}

int main(void) {
    // systemd passes the listening socket first, then OpenFile=/dev/uhid.
    int client = accept4(3, NULL, NULL, SOCK_CLOEXEC);
    if (client < 0) return 1;
    struct ucred peer;
    socklen_t size = sizeof peer;
    if (getsockopt(client, SOL_SOCKET, SO_PEERCRED, &peer, &size) ||
        sd_uid_is_on_seat(peer.uid, 1, "seat0") <= 0) return 0;
    int result = serve(client, 4);
    close(4);
    close(client);
    if (result) perror("AULA battery");
    return result != 0;
}
