using HidSharp;
using Microsoft.Win32.SafeHandles;
using System.Runtime.InteropServices;
using static Aula.Packets;

namespace Aula;

internal static class Devices
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern SafeFileHandle CreateFile(string path, uint access, uint share, nint attributes, uint creation, uint flags, nint template);
    [DllImport("hid.dll")] static extern bool HidD_GetPreparsedData(SafeFileHandle h, out IntPtr data);
    [DllImport("hid.dll")] static extern bool HidD_FreePreparsedData(IntPtr data);
    [DllImport("hid.dll")] static extern int HidP_GetCaps(IntPtr data, [Out] ushort[] caps);

    public static HidDevice? Find(int page)
    {
        bool usb = page != 0xff60;
        var list = DeviceList.Local.GetHidDevices(usb ? 0xc45 : 0x5ac, usb ? 0x800a : 0x24f);
        return list.Where(d =>
        {
            using var h = CreateFile(d.DevicePath, 0, 3, 0, 3, 0, 0);
            if (h.IsInvalid || !HidD_GetPreparsedData(h, out var data))
                return false;
            try
            {
                ushort[] caps = new ushort[32];
                return HidP_GetCaps(data, caps) == 0x110000 && caps[1] == page &&
                   (page != 0xff13 || caps[0] == 1 && caps[4] == 65 &&
                    d.GetProductName().Replace(" ", "").Equals("AULAF75Max", StringComparison.OrdinalIgnoreCase));
            }
            finally { HidD_FreePreparsedData(data); }
        }).SingleOrDefault();
    }
}
internal sealed class Keyboard : IDisposable
{
    readonly HidDevice device;
    readonly HidStream io;
    public string Path => device.DevicePath;
    public bool Usb
    {
        get;
    }
    public Keyboard(bool usb)
    {
        Usb = usb;
        device = Devices.Find(usb ? 0xff13 : 0xff60) ?? throw new IOException(usb ? Strings.T("Подключите USB-C") : Strings.T("Подключите приёмник"));
        io = device.Open();
        io.ReadTimeout = 300;
        io.WriteTimeout = 1000;
    }
    public void Dispose() => io.Dispose();

    void Feature(byte[] data, int delay = 35)
    {
        if (!Usb || data.Length != 64)
            throw new InvalidOperationException();
        Thread.Sleep(delay);
        io.SetFeature([0, .. data]);
    }
    byte[] Read()
    {
        byte[] response = new byte[65];
        io.GetFeature(response);
        return response[1..];
    }
    byte[] Confirm(byte op, int count = 0, byte slot = 0)
    {
        Feature(Command(op, count, slot));
        for (int i = 0; i < 6; i++)
        {
            Thread.Sleep(50);
            var r = Read();
            if (r[0] == 4 && r[1] == op && r[3] == 1)
                return r;
        }
        throw new IOException(Strings.T("Нет подтверждения USB: ") + op.ToString("X2"));
    }
    public string InspectKeymap()
    {
        Confirm(0x18);
        try
        {
            var pages = new List<byte[]> { Confirm(0x11, 9) };
            for (int i = 0; i < 8; i++)
            {
                Thread.Sleep(40);
                pages.Add(Read());
            }
            return string.Join(Environment.NewLine, pages.Select((page, i) =>
                $"{i:D2}  {BitConverter.ToString(page).Replace('-', ' ')}"));
        }
        finally { Confirm(2); }
    }

    void Table(byte op, byte[] data, byte slot = 0)
    {
        Confirm(op == 0x15 ? (byte)0x19 : (byte)0x18);
        Confirm(op, data.Length / 64, slot);
        foreach (var chunk in data.Chunk(64))
            Feature(chunk);
        Thread.Sleep(40);
        if (op is 0x15 or 0x23)
            _ = Read();
        Confirm(2);
        if (op != 0x15 && op != 0x28 && op != 0x17)
            Feature(Command(0xf0));
    }
    void Output(byte[] data)
    {
        int length = device.GetMaxOutputReportLength();
        if (Usb || length < 33 || data.Length != 32)
            throw new InvalidDataException();
        var report = new byte[length];
        data.CopyTo(report, 1);
        io.Write(report);
    }
    byte[] Wait(byte[] header)
    {
        var end = Environment.TickCount64 + 300;
        while (Environment.TickCount64 < end)
        {
            byte[] r = new byte[device.GetMaxInputReportLength()];
            int n = io.Read(r, 0, r.Length);
            if (n > header.Length && r[0] == 0 && r.AsSpan(1, n - 1).StartsWith(header))
                return r[1..n];
        }
        throw new TimeoutException();
    }
    public int? Charge()
    {
        Output(Radio(0x20, 1));
        try
        {
            return Battery(Wait([0x20, 1]));
        }
        catch (TimeoutException) { return null; }
    }
    void WriteReports(IEnumerable<byte[]> packets)
    {
        Charge();
        foreach (var p in packets)
        {
            for (int retry = 0; ; retry++)
            {
                Output(p);
                try
                {
                    Wait(p[..3]);
                    break;
                }
                catch (TimeoutException) when (retry < 3) { }
            }
            Thread.Sleep(35);
        }
    }
    // Keyboards are created per operation, so the last successfully applied
    // shared settings live here process-wide; they change only after a
    // report was written without error.
    static readonly object SettingsLock = new();
    static SharedSettings saved = new();
    static SharedSettings Snapshot()
    {
        lock (SettingsLock) return saved.Clone();
    }
    static void Commit(SharedSettings settings)
    {
        lock (SettingsLock) saved = settings;
    }
    public void Configure(byte level, byte sleep, bool game)
    {
        var next = Snapshot();
        next.ApplyPerformance(level, sleep);
        next.ApplyGameMode(game);
        WriteReports([next.Report()]);
        Commit(next);
    }
    public void ConfigurePerformance(byte level, byte sleep)
    {
        var next = Snapshot();
        next.ApplyPerformance(level, sleep);
        WriteReports([next.Report()]);
        Commit(next);
    }
    public void ConfigureGameMode(bool game)
    {
        var next = Snapshot();
        next.ApplyGameMode(game);
        WriteReports([next.Report()]);
        Commit(next);
    }
    public void Apply(Light l)
    {
        var block = Lighting(l);
        if (Usb)
        {
            Table(0x13, block);
            if (l.Mode == 128)
                Table(0x23, Pixels(l));
        }
        else
        {
            var rgb = Radio(5, 16, 0, block.AsSpan(0, 16));
            if (l.Mode == 128)
                WriteReports([rgb, .. Reports(0x14, Pixels(l))]);
            else
            {
                Output(Radio(15));
                Thread.Sleep(50);
                Output(rgb);
            }
        }
    }
    public void Assign(bool fn, Dictionary<int, Binding> map, List<List<Stroke>> macros)
    {
        var layer = Layer(map, macros.Count);
        if (map.Values.Any(a => a.Kind == 6))
        {
            var lib = Library(macros);
            if (Usb)
                Table(0x15, Pad(lib, 64));
            else
                WriteReports(Reports(9, lib));
        }
        if (Usb)
            Table(fn ? (byte)0x27 : (byte)0x11, layer);
        else
            WriteReports(Reports(fn ? (byte)18 : (byte)16, layer));
    }
    public void Sync() => Table(0x28, Clock(DateTime.Now));
    public void Reset()
    {
        Table(0x15, new byte[512]);
        Table(0x11, new byte[576]);
        Table(0x27, new byte[576]);
        Table(0x13, Lighting(new(11, 0xff0000, 5, 3, 0, true)));
        var display = new byte[64];
        display[1] = 1;
        display[6] = 2;
        display[8] = 2;
        Table(0x17, display, 1);
    }
    public void StartLive()
    {
        // Unlike a configuration transfer, the live session has no ready bit.
        foreach (var packet in new[] { Command(0x18), Command(0x28, 1), Clock(DateTime.Now), Command(2) })
        {
            Feature(packet, 0);
            Thread.Sleep(7);
            Read();
        }
        Thread.Sleep(200);
    }
    public void Live(int color, byte level, Dictionary<int, int>? pixels = null)
    {
        var l = new Light(1, color, level, Pixels: pixels);
        if (!Usb)
        {
            Output(Radio(5, 16, 0, Lighting(l).AsSpan(0, 16)));
            return;
        }
        Feature(Command(0x20, 8), 0);
        Thread.Sleep(7);
        Read();
        var live = Pixels(l, true);
        for (int i = 0; i < live.Length; i++)
            if (i % 4 != 0) live[i] = (byte)(live[i] * level / 5);
        foreach (var p in live.Chunk(64))
            Feature(p, 3);
        Feature(Command(2), 6);
        Thread.Sleep(7);
        Read();
    }
    public void Upload(byte[] bytes, byte slot, IProgress<int> status)
    {
        var raw = Devices.Find(0xff68) ?? throw new IOException(Strings.T("Нет интерфейса дисплея"));
        if (raw.GetMaxOutputReportLength() != 4097 || bytes.Length % 4096 != 0 || slot == 0)
            throw new InvalidDataException();
        using var output = raw.Open();
        output.ReadTimeout = 350;
        output.WriteTimeout = 2000;
        byte[] ack = new byte[raw.GetMaxInputReportLength()];
        void Drain()
        {
            try
            {
                if (output.Read(ack, 0, ack.Length) == 0)
                    throw new EndOfStreamException();
            }
            catch (TimeoutException) { }
        }
        Confirm(0x18);
        Confirm(0x72, bytes.Length / 4096, slot);
        Drain();
        int index = 0;
        foreach (var chunk in bytes.Chunk(4096))
        {
            output.Write([0, .. chunk]);
            Drain();
            status.Report(++index * 409600 / bytes.Length);
        }
        Confirm(2);
    }
}
