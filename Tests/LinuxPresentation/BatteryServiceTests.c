// Exercise the real report generator without /dev/uhid, logind or privileges.
#define main service_main
#include "../../tools/linux/aula-battery.c"
#undef main
#include <assert.h>
#include <sys/wait.h>

int sd_uid_is_on_seat(uid_t uid, int active, const char *seat) {
    (void)uid; (void)active; (void)seat;
    return 0;
}

static struct uhid_event receive_event(int fd, uint32_t type) {
    struct uhid_event event;
    assert(read(fd, &event, sizeof event) == sizeof event);
    assert(event.type == type);
    return event;
}

int main(void) {
    alarm(5);
    int app[2], hid[2];
    assert(socketpair(AF_UNIX, SOCK_STREAM, 0, app) == 0);
    assert(socketpair(AF_UNIX, SOCK_SEQPACKET, 0, hid) == 0);
    pid_t child = fork();
    assert(child >= 0);
    if (child == 0) {
        close(app[0]);
        close(hid[0]);
        _exit(serve(app[1], hid[1]) != 0);
    }
    close(app[1]);
    close(hid[1]);
    uint8_t levels[] = {100, 0, 61};
    assert(write(app[0], levels, sizeof levels) == sizeof levels);
    struct uhid_event event = receive_event(hid[0], UHID_CREATE2);
    assert(strcmp((char *)event.u.create2.name, "AULA F75 Max") == 0);
    for (size_t i=0; i<sizeof levels; i++) {
        event = receive_event(hid[0], UHID_INPUT2);
        assert(event.u.input2.size == 2 && event.u.input2.data[0] == 0);
        assert(event.u.input2.data[1] == levels[i]);
    }
    // Drain the short registration burst before testing GET_REPORT.
    for (int i=0; i<10; i++) {
        event = receive_event(hid[0], UHID_INPUT2);
        assert(event.u.input2.data[0] == 0 && event.u.input2.data[1] == 61);
    }
    struct uhid_event request = {.type = UHID_GET_REPORT};
    request.u.get_report.id = 17;
    assert(emit(hid[0], &request) == 0);
    event = receive_event(hid[0], UHID_GET_REPORT_REPLY);
    assert(event.u.get_report_reply.id == 17 && event.u.get_report_reply.size == 2);
    assert(event.u.get_report_reply.data[0] == 0 && event.u.get_report_reply.data[1] == 61);
    uint8_t invalid = 101;
    assert(write(app[0], &invalid, 1) == 1);
    assert(read(hid[0], &event, sizeof event) == 0);
    int status;
    assert(waitpid(child, &status, 0) == child && WIFEXITED(status) && !WEXITSTATUS(status));
    return 0;
}
