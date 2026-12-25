#include <sys/socket.h>
#include <sys/un.h>

#ifndef AULA_BATTERY_SOCKET
#define AULA_BATTERY_SOCKET "/run/aula-battery.sock"
#endif

// Closing this connection also removes the virtual keyboard. A missing
// service must never block the GTK thread or affect the in-app reading.
static void publish_receiver_battery(AulaLinuxUI *ui, int percent) {
    if (!ui->closed && !ui->bluetooth_connected && ui->dongle_count > 0 &&
        percent >= 0 && percent <= 100) {
        const struct sockaddr_un address = {.sun_family = AF_UNIX, .sun_path = AULA_BATTERY_SOCKET};
        uint8_t level = (uint8_t)percent;
        if (ui->battery_socket >= 0) {
            if (send(ui->battery_socket, &level, 1, MSG_NOSIGNAL) == 1) return;
            close(ui->battery_socket);
        }
        ui->battery_socket = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
        if (ui->battery_socket < 0) return;
        if (connect(ui->battery_socket, (const struct sockaddr *)&address, sizeof address) == 0 &&
            send(ui->battery_socket, &level, 1, MSG_NOSIGNAL) == 1) return;
    }
    if (ui->battery_socket >= 0) close(ui->battery_socket);
    ui->battery_socket = -1;
}
