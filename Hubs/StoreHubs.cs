using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.SignalR;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;

namespace HelmetCartelOrderingAndManagementSys.Hubs;

public sealed class InventoryHub : Hub
{
    internal static IHubContext<InventoryHub> Channel { get; set; }
    public static Task VariantChanged(int variantId,bool isActive) => Channel.Clients.All.SendAsync("variantStatusChanged",new {variantId,isActive});
    public static void BroadcastStockUpdate(int variantId,string sku,int newStock,bool isLowStock,string changeSource) =>
        Channel.Clients.All.SendAsync("stockUpdated",new {variantId,sku,newStock,isLowStock,changeSource}).GetAwaiter().GetResult();
    public static void BroadcastLowStockAlert(int inventoryId,string sku,int currentStock,string severity) =>
        Channel.Clients.All.SendAsync("lowStockAlert",new {inventoryId,sku,currentStock,severity}).GetAwaiter().GetResult();
}
[Authorize(Roles="Admin,Staff")]
public sealed class OrderHub : Hub
{
    internal static IHubContext<OrderHub> Channel { get; set; }
    internal static IHubContext<CustomerOrderHub> CustomerChannel { get; set; }
    public static void NotifyNewOrder(OrderSummaryDto order) => Channel.Clients.All.SendAsync("newOrderReceived",order).GetAwaiter().GetResult();
    public static void NotifyOrderStatusChanged(int orderId,string orderNumber,string newStatus,int? userId=null)
    {
        var payload=new {orderId,orderNumber,newStatus};
        Channel.Clients.All.SendAsync("orderStatusChanged",payload).GetAwaiter().GetResult();
        if(userId.HasValue) CustomerChannel.Clients.User(userId.ToString()).SendAsync("orderStatusChanged",payload).GetAwaiter().GetResult();
    }
}
[Authorize]
public sealed class CustomerOrderHub : Hub {}
