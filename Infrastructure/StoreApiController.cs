using Microsoft.AspNetCore.Mvc;
using System.Security.Claims;
namespace HelmetCartelOrderingAndManagementSys.Controllers.Api;

[ApiController]
public abstract class StoreApiController : ControllerBase
{
    protected int ActorUserId => int.Parse(User.FindFirstValue(ClaimTypes.NameIdentifier));
    protected IActionResult InternalServerError(Exception error = null)
    {
        HttpContext.RequestServices.GetRequiredService<ILogger<StoreApiController>>().LogError(error, "API request failed");
        return Problem();
    }
}
