namespace Aula;

public record Key(string Name, byte Index, byte Usage);
public record Light(byte Mode = 1, int Color = 0x0099ff, byte Level = 4, byte Speed = 3, byte Direction = 0, bool Rainbow = false, Dictionary<int, int>? Pixels = null);
public record Stroke(byte Usage, bool Down, ushort Delay);
public record Binding(byte Kind, ushort Value);
public static class Packets
{
    // ANSI positions from F75MaxKeymap. Fn only has an LED.
    public static readonly Key[] Keys = [
        new("Esc",1,0x29),
        new("F1",2,0x3a),
        new("F2",3,0x3b),
        new("F3",4,0x3c),
        new("F4",5,0x3d),
        new("F5",6,0x3e),
        new("F6",7,0x3f),
        new("F7",8,0x40),
        new("F8",9,0x41),
        new("F9",10,0x42),
        new("F10",11,0x43),
        new("F11",12,0x44),
        new("F12",13,0x45),
        new("`",19,0x35),
        new("1",20,0x1e),
        new("2",21,0x1f),
        new("3",22,0x20),
        new("4",23,0x21),
        new("5",24,0x22),
        new("6",25,0x23),
        new("7",26,0x24),
        new("8",27,0x25),
        new("9",28,0x26),
        new("0",29,0x27),
        new("-",30,0x2d),
        new("=",31,0x2e),
        new("Backspace",103,0x2a),
        new("Del",119,0x4c),
        new("Tab",37,0x2b),
        new("Q",38,0x14),
        new("W",39,0x1a),
        new("E",40,0x08),
        new("R",41,0x15),
        new("T",42,0x17),
        new("Y",43,0x1c),
        new("U",44,0x18),
        new("I",45,0x0c),
        new("O",46,0x12),
        new("P",47,0x13),
        new("[",48,0x2f),
        new("]",49,0x30),
        new("\\",67,0x31),
        new("PgUp",118,0x4b),
        new("Caps",55,0x39),
        new("A",56,0x04),
        new("S",57,0x16),
        new("D",58,0x07),
        new("F",59,0x09),
        new("G",60,0x0a),
        new("H",61,0x0b),
        new("J",62,0x0d),
        new("K",63,0x0e),
        new("L",64,0x0f),
        new(";",65,0x33),
        new("'",66,0x34),
        new("Enter",85,0x28),
        new("PgDn",121,0x4e),
        new("LShift",73,0xe1),
        new("Z",74,0x1d),
        new("X",75,0x1b),
        new("C",76,0x06),
        new("V",77,0x19),
        new("B",78,0x05),
        new("N",79,0x11),
        new("M",80,0x10),
        new(",",81,0x36),
        new(".",82,0x37),
        new("/",83,0x38),
        new("RShift",84,0xe5),
        new("Up",101,0x52),
        new("End",120,0x4d),
        new("Ctrl",91,0xe0),
        new("Win",92,0xe3),
        new("LAlt",93,0xe2),
        new("Space",94,0x2c),
        new("RAlt",95,0xe6),
        new("Left",99,0x50),
        new("Down",100,0x51),
        new("Right",102,0x4f),
    ];
    public static readonly int[] Leds = Keys.Select(k => (int)k.Index).Append(96)
        .Except([99, 100, 102]).Concat([97, 98, 99, 100, 102]).ToArray();

    public static byte[] Command(byte op, int count = 0, byte slot = 0)
    {
        var p = new byte[64];
        p[0] = 4;
        p[1] = op;
        p[2] = slot;
        p[8] = (byte)count;
        p[9] = (byte)(count >> 8);
        return p;
    }
    public static byte[] Clock(DateTime t)
    {
        var p = new byte[64];
        p[1] = 1;
        p[2] = 0x5a;
        p[3] = (byte)(t.Year - 2000);
        p[4] = (byte)t.Month;
        p[5] = (byte)t.Day;
        p[6] = (byte)t.Hour;
        p[7] = (byte)t.Minute;
        p[8] = (byte)t.Second;
        p[10] = (byte)t.DayOfWeek;
        return Seal(p);
    }
    static byte[] Seal(byte[] b)
    {
        b[^2] = 0xaa;
        b[^1] = 0x55;
        return b;
    }
    public static byte[] Radio(byte op, byte length = 0, byte index = 0, ReadOnlySpan<byte> body = default)
    {
        var b = new byte[32];
        b[0] = op;
        b[1] = length;
        b[2] = index;
        body.CopyTo(b.AsSpan(3, 28));
        b[31] = (byte)b.Sum(x => (int)x);
        return b;
    }
    public static int? Battery(ReadOnlySpan<byte> packet) =>
        packet is [0x20, 1, _, > 0 and <= 100, ..] ? packet[3] : null;

    public static byte[] Performance(byte response, byte sleep, bool game)
    {
        if (response is < 1 or > 5 || sleep > 3)
            throw new ArgumentOutOfRangeException();
        byte g = (byte)(game ? 1 : 0);
        // Report bytes 4-7 mirror the byte-12 restriction aggregate (g);
        // hardcoding them to 1 engages the Win/Alt+Tab/Alt+F4 locks on
        // every settings packet, including plain response/sleep updates.
        // Byte 8 (fnSwitch) stays 0 so settings packets never latch Fn.
        return Radio(7, 16, 0, [0, g, g, g, g, 0, sleep, 0, response, g, g, g, g, 0, 0xaa, 0x55]);
    }

    // Effective fields of the shared op-7 settings report: response, sleep,
    // Fn and Game Mode travel in one packet, so every write must replay the
    // fields it does not change. Callers keep the last successfully applied
    // settings here (defaults match packets sent before any settings were
    // applied) and only replace them after a report was sent without error.
    public sealed class SharedSettings
    {
        public byte Response = 1;
        public byte Sleep = 1;
        public byte Fn;
        public bool Game;

        public SharedSettings Clone() => (SharedSettings)MemberwiseClone();

        public void ApplyPerformance(byte response, byte sleep)
        {
            if (response is < 1 or > 5 || sleep > 3)
                throw new ArgumentOutOfRangeException();
            Response = response;
            Sleep = sleep;
        }

        public void ApplyGameMode(bool game) => Game = game;

        public byte[] Report()
        {
            byte g = (byte)(Game ? 1 : 0);
            return Radio(7, 16, 0, [0, g, g, g, g, Fn, Sleep, 0, Response, g, g, g, g, 0, 0xaa, 0x55]);
        }
    }
    static void Rgb(byte[] b, int i, int color)
    {
        b[i] = (byte)(color >> 16);
        b[i + 1] = (byte)(color >> 8);
        b[i + 2] = (byte)color;
    }
    public static byte[] Lighting(Light l)
    {
        if (l.Mode > 19 && l.Mode != 128 || l.Level is < 1 or > 5 || l.Speed is < 1 or > 5 || l.Direction > 3)
            throw new ArgumentOutOfRangeException();
        var b = new byte[64];
        b[0] = l.Mode;
        b[14] = 0xaa;
        b[15] = 0x55;
        if (l.Mode != 0)
            b[9] = l.Level;
        if (l.Mode is > 0 and < 128)
        {
            Rgb(b, 1, l.Color);
            b[8] = (byte)(l.Rainbow ? 1 : 0);
            b[10] = l.Speed;
            b[11] = l.Direction;
        }
        return b;
    }
    public static byte[] Pixels(Light l, bool live = false)
    {
        var b = new byte[live ? 512 : 576];
        int i = 0;
        foreach (int k in Leds)
        {
            int pos = 4 * (live ? i++ : k);
            b[pos] = (byte)k;
            Rgb(b, pos + 1, l.Pixels?.GetValueOrDefault(k) ?? l.Color);
        }
        return live ? b : Seal(b);
    }
    public static byte[] Layer(Dictionary<int, Binding> map, int slots)
    {
        var b = new byte[576];
        foreach (var (index, a) in map)
        {
            if (!Keys.Any(k => k.Index == index))
                throw new InvalidDataException();
            int pos = index * 4;
            var v = a.Value;
            b[pos] = a.Kind;
            switch (a.Kind)
            {
                case 2 when v is >= 224 and <= 231:
                    b[pos + 1] = (byte)(1 << (v - 224));
                    break;
                case 2 when Keys.Any(k => k.Usage == v):
                    b[pos + 2] = (byte)v;
                    break;
                case 3 when v > 0:
                    b[pos + 1] = (byte)v;
                    b[pos + 2] = (byte)(v >> 8);
                    break;
                case 6 when v < slots:
                    b[pos + 1] = (byte)v;
                    b[pos + 3] = 1;
                    break;
                default:
                    throw new InvalidDataException();
            }
        }
        return Seal(b);
    }
    public static byte[] Library(List<List<Stroke>> macros)
    {
        if (macros.Count > 100 || macros.Sum(m => m.Count + 1) > 337)
            throw new InvalidDataException("Превышен объём макросов");
        var b = new List<byte>(new byte[400]);
        for (int i = 0; i < macros.Count; i++)
        {
            var events = macros[i];
            var held = new HashSet<byte>();
            b[i * 4] = (byte)b.Count;
            b[i * 4 + 1] = (byte)(b.Count >> 8);
            b.AddRange([(byte)(events.Count * 2), (byte)(events.Count >> 7), 0, 0, 0, 0, 0, 0]);
            foreach (var e in events)
            {
                if (e.Usage == 0 || !(e.Down ? held.Add(e.Usage) : held.Remove(e.Usage)))
                    throw new InvalidDataException();
                int ms = Math.Max(10, (int)e.Delay);
                b.AddRange([0, 0, e.Usage, (byte)(e.Down ? 0xb0 : 0x30), (byte)ms, (byte)(ms >> 8), 0, 0x50]);
            }
            if (held.Count > 0 || events.Count == 0)
                throw new InvalidDataException();
        }
        return b.ToArray();
    }
    public static byte[] Pad(byte[] b, int size)
    {
        Array.Resize(ref b, ((b.Length + size - 1) / size + 1) * size);
        return Seal(b);
    }
    public static IEnumerable<byte[]> Reports(byte op, byte[] table)
    {
        int tail = table.Length % 28;
        if (op == 9)
            table = Pad(table, 28);
        return table.Chunk(28).Select((chunk, i) => Radio(op,
            (byte)(op == 9 && (i + 1) * 28 == table.Length ? tail : chunk.Length), (byte)i, chunk));
    }
}
