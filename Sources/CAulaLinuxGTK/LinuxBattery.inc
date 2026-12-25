// All battery requests (manual and periodic) feed this state. The window and
// tray only present it; neither owns a separate battery cache or HID query.
typedef struct {
    const char *connection;
    int percent;
} DisplayedBattery;

// Use the same active transport and reading in the window and tray.
static DisplayedBattery displayed_battery(const AulaLinuxUI *ui) {
    if (ui->bluetooth_connected)
        return (DisplayedBattery){"Bluetooth", ui->bluetooth_battery_percent};
    if (receiver_connected(ui))
        return (DisplayedBattery){"2.4G", ui->battery_percent};
    return (DisplayedBattery){NULL, -1};
}

static void format_battery_value(char *buffer, gsize capacity, DisplayedBattery battery) {
    if (battery.percent >= 0 && battery.percent <= 100)
        g_snprintf(buffer, capacity, "%d%%", battery.percent);
    else
        g_strlcpy(buffer, L("Unknown"), capacity);
}

static void receive_receiver_battery(AulaLinuxUI *ui, int percent) {
    if (ui->bluetooth_connected) return;
    ui->battery_percent = percent >= 0 && percent <= 100 ? percent : -1;
    ui->last_battery_query_usec = g_get_monotonic_time();
}

static gboolean query_battery(AulaLinuxUI *ui, gboolean log_result) {
    (void)log_result;
    if (ui->bluetooth_connected) {
        tray_read_bluetooth_battery(ui, TRUE);
        return TRUE;
    }
    if (ui->busy || ui->reactive_cancel || !receiver_connected(ui)) return FALSE;
    start_command(ui, 8);
    return TRUE;
}
