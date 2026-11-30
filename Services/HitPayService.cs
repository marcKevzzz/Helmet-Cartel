using System;
using System.Collections.Generic;

using System.Net.Http;
using System.Threading.Tasks;
using HelmetCartelOrderingAndManagementSys.Constants;
using HelmetCartelOrderingAndManagementSys.Infrastructure;
using HelmetCartelOrderingAndManagementSys.Models.DTOs;
using Newtonsoft.Json;

namespace HelmetCartelOrderingAndManagementSys.Services
{
    public class HitPayService : IHitPayService
    {
        private readonly IHitPaySignatureValidator _signatureValidator;
        private readonly HttpClient _client;
        private readonly string _publicBaseUrl;
        private readonly string _apiKey;
        private readonly string _salt;
        private readonly string _baseUrl;

        public HitPayService(HttpClient client, IHitPaySignatureValidator signatureValidator, IConfiguration configuration)
        {
            _client = client;
            _publicBaseUrl = configuration["HitPay:PublicBaseUrl"];
            _signatureValidator = signatureValidator ?? throw new ArgumentNullException(nameof(signatureValidator));
            _apiKey = configuration["HitPay:ApiKey"] ?? "";
            _salt = configuration["HitPay:Salt"] ?? "";
            _baseUrl = configuration["HitPay:BaseUrl"] ?? AppConstants.HitPay.SandboxUrl;
        }

        public async Task<HitPayPaymentResponse> CreatePaymentRequestAsync(OrderSummaryDto order)
        {
            try
            {
                if (!string.IsNullOrWhiteSpace(_apiKey) && Uri.TryCreate(_publicBaseUrl, UriKind.Absolute, out var site) && site.Scheme == Uri.UriSchemeHttps)
                {


                    var formValues = new Dictionary<string, string>
                    {
                        { "amount", order.TotalAmount.ToString("F2", System.Globalization.CultureInfo.InvariantCulture) },
                        { "currency", AppConstants.HitPay.Currency },
                        { "reference_number", order.OrderNumber },
                        { "email", order.CustomerEmail ?? "" },
                        { "name", order.CustomerName ?? "" },
                        { "phone", order.CustomerPhone ?? "" },
                        { "webhook", new Uri(site, "/api/v1/payments/hitpay-webhook").AbsoluteUri },
                        { "redirect_url", new Uri(site, "/Store/Profile?tab=orders").AbsoluteUri }
                    };

                    using var request = new HttpRequestMessage(HttpMethod.Post, new Uri(new Uri(_baseUrl.TrimEnd('/') + "/"), "payment-requests"));
                    request.Headers.Add(AppConstants.HitPay.HeaderApiKey, _apiKey);
                    request.Content = new FormUrlEncodedContent(formValues);
                    using var response = await _client.SendAsync(request).ConfigureAwait(false);

                    if (response.IsSuccessStatusCode)
                    {
                        var content = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
                        return JsonConvert.DeserializeObject<HitPayPaymentResponse>(content);
                    }
                }
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"[HitPayService] Failed calling HitPay API: {ex.Message}");
            }

            return null;
        }

        public bool VerifyWebhookSignature(IDictionary<string, string> payload)
        {
            if (payload == null || !payload.ContainsKey("hmac"))
                return false;

            var receivedHmac = payload["hmac"];
            return _signatureValidator.ValidateSignature(payload, receivedHmac, _salt);
        }

        public async Task<bool> ProcessWebhookNotificationAsync(HitPayWebhookPayload payload)
        {
            if (payload == null) return false;
            // Handled in payments controller or order service confirmation
            return await Task.FromResult(payload.Status == "completed").ConfigureAwait(false);
        }
    }
}
