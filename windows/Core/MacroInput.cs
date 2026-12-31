namespace Aula;

// PC set 1 scan codes are independent of the active Windows input language.
public static class MacroInput
{
    public static byte Usage(uint scan, bool extended)
    {
        if (extended)
            return scan switch
            {
                28 => 0x58, 29 => 0xe4, 56 => 0xe6, 72 => 0x52, 73 => 0x4b,
                75 => 0x50, 77 => 0x4f, 79 => 0x4d, 80 => 0x51, 81 => 0x4e,
                83 => 0x4c, 91 => 0xe3, 92 => 0xe7, _ => 0
            };
        ReadOnlySpan<byte> usages = [
            0, 41, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 45, 46, 42, 43,
            20, 26, 8, 21, 23, 28, 24, 12, 18, 19, 47, 48, 40, 224,
            4, 22, 7, 9, 10, 11, 13, 14, 15, 51, 52, 53, 225, 49,
            29, 27, 6, 25, 5, 17, 16, 54, 55, 56, 229, 85, 226, 44, 57,
            58, 59, 60, 61, 62, 63, 64, 65, 66, 67
        ];
        return scan < usages.Length ? usages[(int)scan] : (byte)(scan switch { 87 => 68, 88 => 69, _ => 0 });
    }
}
