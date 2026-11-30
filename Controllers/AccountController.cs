using System.Security.Claims;
using System.Text.RegularExpressions;
using System.ComponentModel.DataAnnotations;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Services;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.RateLimiting;

namespace HelmetCartel.Controllers;

[ResponseCache(NoStore = true, Location = ResponseCacheLocation.None)]
[AutoValidateAntiforgeryToken]
public class AccountController(IAuthService accounts) : Controller
{
    private int UserId => int.Parse(User.FindFirstValue(ClaimTypes.NameIdentifier)!);

    [HttpGet("/Account/Login"), HttpGet("/Pages/Auth/Auth.aspx"), HttpGet("/Pages/Auth.aspx")]
    public IActionResult Login(string? returnUrl, string? mode)
    {
        ViewBag.ReturnUrl = Url.IsLocalUrl(returnUrl) ? returnUrl : null;
        if (Request.Query["sessionExpired"] == "1")
            Notice("Your session has expired. Please sign in again.", "info");
        else if (Request.Query["authRequired"] == "1")
            Notice("Please sign in to access your account.", "info");
        return View("Login", string.Equals(mode, "signup", StringComparison.OrdinalIgnoreCase));
    }

    [HttpGet("/Account/Register")]
    public IActionResult Register(string? returnUrl) => Login(returnUrl, "signup");

    [EnableRateLimiting("account-entry"), HttpPost("/Account/Login")]
    public async Task<IActionResult> LoginForm(LoginRequestDto input, string? returnUrl)
    {
        var user = await Authenticate(input);
        if (user == null)
        {
            Notice("Invalid email or password.", "error");
            return Login(returnUrl, null);
        }
        Notice($"Welcome back, {user.FirstName}!");
        return Finish(user, returnUrl);
    }

    [EnableRateLimiting("account-entry"), HttpPost("/Account/Register")]
    public async Task<IActionResult> RegisterForm(RegisterRequestDto input, string? confirmPassword, bool agree, string? returnUrl)
    {
        if (!agree || input.Password != confirmPassword)
        {
            Notice(!agree ? "Please accept the terms and policies." : "Passwords do not match.", "error");
            return Register(returnUrl);
        }
        var result = await Create(input);
        if (result.User == null)
        {
            Notice(result.Error!, "error");
            return Register(returnUrl);
        }
        Notice($"Welcome to Helmet Cartel, {result.User.FirstName}!");
        return Finish(result.User, returnUrl);
    }

    private IActionResult Finish(UserProfileDto user, string? returnUrl) =>
        Url.IsLocalUrl(returnUrl) ? LocalRedirect(returnUrl!) :
        Redirect(user.Role is "Admin" or "Staff" ? "/Admin/Dashboard" : "/");

    [HttpPost("/Account/Logout"), Authorize]
    public async Task<IActionResult> Logout()
    {
        await HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
        Notice("You have been signed out successfully.");
        return Redirect("/Account/Login");
    }

    private void Notice(string message, string type = "success")
    {
        TempData["ToastMessage"] = message;
        TempData["ToastType"] = type;
    }

    private async Task<UserProfileDto?> Authenticate(LoginRequestDto? input)
    {
        if (string.IsNullOrWhiteSpace(input?.Email) || string.IsNullOrEmpty(input.Password)
            || input.Email.Length > 256 || input.Password.Length > 4096) return null;
        var result = await accounts.AuthenticateAsync(input);
        if (result?.User != null) await SetCookie(result.User, input.RememberMe);
        return result?.User;
    }

    private async Task<(UserProfileDto? User, string? Error)> Create(RegisterRequestDto? input)
    {
        if (input == null || string.IsNullOrWhiteSpace(input.Email) || input.Email.Length > 256 || !new EmailAddressAttribute().IsValid(input.Email)
            || string.IsNullOrWhiteSpace(input.FirstName) || input.FirstName.Length > 100
            || string.IsNullOrWhiteSpace(input.LastName) || input.LastName.Length > 100
            || input.Password is not {Length: >= 6 and <= 4096})
            return (null, "Enter your name, a valid email, and a password of at least six characters.");
        if (input.PhoneNumber is not { Length: > 0 and <= 30 } ||
            !Regex.IsMatch(input.PhoneNumber.Replace(" ", "").Replace("-", ""), @"^(?:\+?63|0)9[0-9]{9}$"))
            return (null, "Enter a valid Philippine mobile number.");
        try
        {
            var result = await accounts.RegisterCustomerAsync(input);
            await SetCookie(result.User, false);
            return (result.User, null);
        }
        catch (InvalidOperationException)
        {
            return (null, "Unable to create the account. Check your email and mobile number.");
        }
    }

    private Task SetCookie(UserProfileDto user, bool remember)
    {
        var scheme = CookieAuthenticationDefaults.AuthenticationScheme;
        var identity = new ClaimsIdentity(new[]
        {
            new Claim(ClaimTypes.NameIdentifier, user.Id.ToString()),
            new Claim(ClaimTypes.Email, user.Email),
            new Claim(ClaimTypes.Name, user.FullName),
            new Claim(ClaimTypes.Role, user.Role)
        }, scheme);
        return HttpContext.SignInAsync(scheme, new ClaimsPrincipal(identity), new AuthenticationProperties
        {
            IsPersistent = remember,
            ExpiresUtc = remember ? DateTimeOffset.UtcNow.AddDays(14) : DateTimeOffset.UtcNow.AddHours(1)
        });
    }

    [EnableRateLimiting("account-entry"), HttpPost("/api/v1/auth/login")]
    public async Task<IActionResult> LoginApi([FromBody] LoginRequestDto input)
    {
        var user = await Authenticate(input);
        return user == null ? BadRequest(new { success = false, message = "Invalid email or password." }) : Ok(new { success = true, data = new { user } });
    }

    [EnableRateLimiting("account-entry"), HttpPost("/api/v1/auth/register")]
    public async Task<IActionResult> RegisterApi([FromBody] RegisterRequestDto input)
    {
        var result = await Create(input);
        return result.User == null ? BadRequest(new { success = false, message = result.Error }) : Ok(new { success = true, data = new { user = result.User } });
    }

    [HttpPost("/api/v1/auth/logout")]
    public async Task<IActionResult> LogoutApi()
    {
        await HttpContext.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
        Notice("You have been signed out successfully.");
        return Ok(new { success = true });
    }

    [Authorize, HttpGet("/api/v1/auth/me")]
    public async Task<IActionResult> Me() => Ok(ApiResponse<UserProfileDto>.Ok(await accounts.GetProfileAsync(UserId)));

    [Authorize, HttpGet("/api/v1/auth/my-orders")]
    public async Task<IActionResult> Orders() => Ok(new { success = true, data = await accounts.GetUserOrdersAsync(UserId) });

    [Authorize, HttpGet("/api/v1/auth/my-orders/{id:int}"), HttpGet("/api/v1/auth/my-orders/by-number/{orderNumber}")]
    public async Task<IActionResult> Order(int? id, string? orderNumber)
    {
        var order = await accounts.GetUserOrderDetailsAsync(UserId, id, orderNumber);
        return order == null ? NotFound(new { success = false, message = "Order not found." }) : Ok(new { success = true, data = order });
    }

    [Authorize, HttpGet("/api/v1/auth/my-payments")]
    public async Task<IActionResult> Payments() => Ok(new { success = true, data = await accounts.GetUserPaymentsAsync(UserId) });

    [Authorize, HttpGet("/api/v1/auth/addresses")]
    public async Task<IActionResult> Addresses() => Ok(new { success = true, data = await accounts.GetUserAddressesAsync(UserId) });

    [Authorize, HttpPost("/api/v1/auth/addresses")]
    public Task<IActionResult> Address([FromBody] SaveUserAddressRequestDto input) =>
        Change(() => accounts.SaveUserAddressAsync(UserId, input));

    [Authorize, HttpDelete("/api/v1/auth/addresses/{id:int}")]
    public async Task<IActionResult> DeleteAddress(int id) => await accounts.DeleteUserAddressAsync(UserId, id)
        ? Ok(new { success = true }) : NotFound(new { success = false, message = "Address not found." });

    [Authorize, HttpPut("/api/v1/auth/profile")]
    public Task<IActionResult> Profile([FromBody] UpdateProfileRequestDto input) =>
        Change(() => accounts.UpdateProfileAsync(UserId, input));

    [Authorize, HttpPut("/api/v1/auth/change-password")]
    public Task<IActionResult> Password([FromBody] ChangePasswordRequestDto input) =>
        Change(() => accounts.ChangePasswordAsync(UserId, input));

    private async Task<IActionResult> Change<T>(Func<Task<T>> update)
    {
        try { return Ok(new { success = true, data = await update() }); }
        catch (ArgumentException ex) { return BadRequest(new { success = false, message = ex.Message }); }
    }
}
