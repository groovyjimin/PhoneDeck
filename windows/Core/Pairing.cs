using System.Globalization;
using System.Numerics;
using System.Security.Cryptography;
using System.Text;

namespace PhoneDeck;

/// <summary>
/// Connects a phone with six digits instead of the QR code. Both sides run a password-authenticated key
/// exchange (CPace-like, RFC 3526 group 14), so listening on the network reveals neither the digits nor
/// the key, and each connection can try only one guess. Same sums as Pairing.swift and the phone page.
/// </summary>
public static class Pairing
{
    public static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(2);
    public const int MaxTries = 5;
    private static readonly BigInteger P = Parse("ffffffffffffffffc90fdaa22168c234c4c6628b80dc1cd129024e088a67cc74020bbea63b139b22514a08798e3404ddef9519b3cd3a431b302b0a6df25f14374fe1356d6d51c245e485b576625e7ec6f44c42e9a637ed6b0bff5cb6f406b7edee386bfb5a899fa5ae9f24117c4b1fe649286651ece45b3dc2007cb8a163bf0598da48361c55d39a69163fa8fd24cf5f83655d23dca3ad961c62f356208552bb9ed529077096966d670c354e4abc9804f1746c08ca18217c32905e462e36ce3be39e772c180e86039b2783a2ec07a28fb5c55df06f4c52c9de2bcbf6955817183995497cea956ae515d2261898fa051015728e5a8aacaa68ffffffffffffffff");

    public static string NewCode() => RandomNumberGenerator.GetInt32(1_000_000).ToString("D6", CultureInfo.InvariantCulture);

    /// <summary>The computer's half: its public value and the shared key. Null when the phone's value is not usable.</summary>
    public static (string b, string key)? Answer(string a, string nonce, string code, byte[]? secret = null)
    {
        if (a.Length != 512 || !a.All(char.IsAsciiHexDigitLower)) return null;
        var theirs = Parse(a);
        // 0, 1 and p-1 would give a shared key that anybody can work out.
        if (theirs < 2 || theirs > P - 2) return null;
        var mine = secret ?? RandomNumberGenerator.GetBytes(32);
        var b = Power(Generator(nonce, code), mine);
        return (b, Shared(nonce, a, b, Power(theirs, mine)));
    }

    public static BigInteger Generator(string nonce, string code)
    {
        var seed = Enumerable.Range(0, 8).SelectMany(i => Hash($"PhoneDeck 1|{nonce}|{code}|{i}")).ToArray();
        return BigInteger.ModPow(new BigInteger(seed, isUnsigned: true, isBigEndian: true), 2, P);
    }

    public static string Power(BigInteger x, byte[] secret) =>
        BigInteger.ModPow(x, new BigInteger(secret, isUnsigned: true, isBigEndian: true), P).ToString("x", CultureInfo.InvariantCulture).TrimStart('0').PadLeft(512, '0');

    public static BigInteger Parse(string hex) => BigInteger.Parse("0" + hex, NumberStyles.HexNumber, CultureInfo.InvariantCulture);

    public static string Shared(string nonce, string a, string b, string z) => Convert.ToHexStringLower(Hash($"PhoneDeck 1|{nonce}|{a}|{b}|{z}"));

    /// <summary>Hides the pairing key on its way to the phone, and proves that it came from this computer.</summary>
    public static (string box, string mac) Seal(string token, string key)
    {
        var box = Convert.ToHexStringLower(Mask(Encoding.UTF8.GetBytes(token), key));
        return (box, Auth.Response(key, "computer|" + box));
    }

    /// <summary>Doing it twice gives the original back.</summary>
    public static byte[] Mask(byte[] data, string key)
    {
        var stream = Enumerable.Range(0, data.Length / 32 + 1).SelectMany(i => HMACSHA256.HashData(Encoding.UTF8.GetBytes(key), Encoding.UTF8.GetBytes("box" + i)));
        return data.Zip(stream, (x, y) => (byte)(x ^ y)).ToArray();
    }

    private static byte[] Hash(string text) => SHA256.HashData(Encoding.UTF8.GetBytes(text));
}
