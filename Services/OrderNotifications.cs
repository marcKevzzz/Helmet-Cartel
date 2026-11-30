using System;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Constants;
using HelmetCartelOrderingAndManagementSys.Hubs;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using HelmetCartelOrderingAndManagementSys.Repositories;

namespace HelmetCartelOrderingAndManagementSys.Services
{
    public sealed class OrderNotifications(AdminDataRepository admin, IInventoryService inventory, ILogger<OrderNotifications> logger)
    {
        public async Task PublishAsync(OrderSummaryDto order, string changeType)
        {
            if (order == null) return;
            try
            {
                await admin.QueryAsync("dbo.sp_RefreshOrderStockAlerts",
                    AdminDataRepository.Param("@OrderId", order.Id)).ConfigureAwait(false);
                foreach (var item in order.Items)
                {
                    var stock = await inventory.GetStockByVariantAsync(item.VariantId).ConfigureAwait(false);
                    if (stock == null) continue;
                    InventoryHub.BroadcastStockUpdate(item.VariantId, stock.SKU, stock.AvailableStock, stock.IsLowStock, changeType);
                    if (stock.IsLowStock)
                        InventoryHub.BroadcastLowStockAlert(stock.InventoryId, stock.SKU, stock.AvailableStock,
                            stock.AvailableStock == 0 ? AppConstants.StockAlertSeverity.Critical : AppConstants.StockAlertSeverity.Low);
                }
                OrderHub.NotifyOrderStatusChanged(order.Id, order.OrderNumber, order.Status, order.UserId);
            }
            catch (Exception ex)
            {
                logger.LogWarning(ex, "Notification failed for committed order {OrderId}", order.Id);
            }
        }
    }
}
