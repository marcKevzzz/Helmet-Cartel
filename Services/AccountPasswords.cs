using System.Security.Cryptography;
using System.Text;
using Microsoft.AspNetCore.Identity;

namespace HelmetCartel.Services;

public static class AccountPasswords
{
    private static readonly PasswordHasher<string> Hasher = new();

    public static string Hash(string password, out string salt)
    {
        // Identity's versioned PBKDF2 format embeds a fresh random salt.
        salt = "IdentityV3";
        return Hasher.HashPassword(string.Empty, password);
    }

    public static bool Verify(string password, string hash, string salt)
    {
        if (salt == "IdentityV3")
            return Hasher.VerifyHashedPassword(string.Empty, hash, password) != PasswordVerificationResult.Failed;

        // Both formats occur in the original database, including unsalted seed records.
        if (hash is not { Length: 64 } || !hash.All(Uri.IsHexDigit)) return false;
        var expected = Convert.FromHexString(hash);
        return CryptographicOperations.FixedTimeEquals(expected, SHA256.HashData(Encoding.UTF8.GetBytes(password + salt)))
             | CryptographicOperations.FixedTimeEquals(expected, SHA256.HashData(Encoding.UTF8.GetBytes(password)));
    }
}
