/**
 * HELMET CARTEL - API CLIENT MODULE
 * Handles fetch calls, JSON payloads and cookie-authenticated requests.
 */

import { APP_CONSTANTS } from './constants.js';

export const ApiClient = {
  async get(url, params = {}) {
    const query = new URLSearchParams(params).toString();
    const fullUrl = query ? `${url}?${query}` : url;
    return this.request(fullUrl, { method: 'GET' });
  },

  async post(url, data = {}) {
    return this.request(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(data)
    });
  },

  async put(url, data = {}) {
    return this.request(url, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(data)
    });
  },

  async getProducts(params = {}) {
    return this.get('/api/v1/products', params);
  },

  async getProductById(id) {
    return this.get(`/api/v1/products/${id}`);
  },

  async getCategories() {
    return this.get('/api/v1/products/categories');
  },

  async getBrands() {
    return this.get('/api/v1/products/brands');
  },

  async createOrder(orderData) {
    return this.post('/api/v1/orders', orderData);
  },

  async getProfile() {
    return this.get(APP_CONSTANTS.ENDPOINTS.AUTH_ME);
  },

  async updateProfile(data) {
    return this.put(APP_CONSTANTS.ENDPOINTS.AUTH_PROFILE, data);
  },

  async changePassword(data) {
    return this.put(APP_CONSTANTS.ENDPOINTS.AUTH_CHANGE_PASSWORD, data);
  },

  async getUserOrders() {
    return this.get(APP_CONSTANTS.ENDPOINTS.AUTH_MY_ORDERS);
  },

  async getUserOrderDetails(id) {
    return this.get(APP_CONSTANTS.ENDPOINTS.AUTH_MY_ORDER_DETAILS(id));
  },

  async getUserPayments() {
    return this.get(APP_CONSTANTS.ENDPOINTS.AUTH_MY_PAYMENTS);
  },

  async getUserAddresses() {
    return this.get(APP_CONSTANTS.ENDPOINTS.AUTH_ADDRESSES);
  },

  async saveUserAddress(data) {
    return this.post(APP_CONSTANTS.ENDPOINTS.AUTH_ADDRESSES, data);
  },

  async deleteUserAddress(id) {
    return this.request(APP_CONSTANTS.ENDPOINTS.AUTH_ADDRESS_BY_ID(id), { method: 'DELETE' });
  },

  isAuthenticated() {
    return !!document.body.dataset.userId;
  },

  getCurrentUser() {
    try {
      const { userId, userName, userRole } = document.body.dataset;
      return userId ? { id: Number(userId), fullName: userName, role: userRole } : null;
    } catch {
      return null;
    }
  },

  async trackOrder(orderNumber) {
    return this.get(APP_CONSTANTS.ENDPOINTS.ORDER_TRACK(orderNumber));
  },

  async cancelOrder(orderId, reason) {
    return this.post(APP_CONSTANTS.ENDPOINTS.ORDER_CANCEL(orderId), { reason });
  },

  async simulatePayment(data) {
    return this.post(APP_CONSTANTS.ENDPOINTS.PAYMENTS_SIMULATE, data);
  },

  async addReview(data) {
    return this.post(APP_CONSTANTS.ENDPOINTS.REVIEWS, data);
  },

  async reportReview(data) {
    return this.post(APP_CONSTANTS.ENDPOINTS.REVIEWS_REPORT, data);
  },

  async getProductReviews(productId) {
    return this.get(APP_CONSTANTS.ENDPOINTS.REVIEWS_PRODUCT(productId));
  },

  async createReturnRequest(data) {
    return this.post(APP_CONSTANTS.ENDPOINTS.RETURNS, data);
  },

  async getOrderReturns(orderId) {
    return this.get(APP_CONSTANTS.ENDPOINTS.RETURNS_ORDER(orderId));
  },

  async adminGetReviews(filter = 'ALL', search = '') {
    const params = new URLSearchParams();
    if (filter) params.append('filter', filter);
    if (search) params.append('search', search);
    return this.get(`${APP_CONSTANTS.ENDPOINTS.ADMIN_REVIEWS}?${params.toString()}`);
  },

  async adminToggleReview(id) {
    return this.post(APP_CONSTANTS.ENDPOINTS.ADMIN_REVIEW_TOGGLE(id));
  },

  async adminDeleteReview(id) {
    return this.request(APP_CONSTANTS.ENDPOINTS.ADMIN_REVIEW_DELETE(id), { method: 'DELETE' });
  },

  async adminGetReturns(status = 'ALL', search = '') {
    const params = new URLSearchParams();
    if (status) params.append('status', status);
    if (search) params.append('search', search);
    return this.get(`${APP_CONSTANTS.ENDPOINTS.ADMIN_RETURNS}?${params.toString()}`);
  },

  async adminGetReturnReplacements(id) {
    return this.get(APP_CONSTANTS.ENDPOINTS.ADMIN_RETURN_REPLACEMENTS(id));
  },

  async adminProcessReturn(id, data) {
    return this.post(APP_CONSTANTS.ENDPOINTS.ADMIN_RETURN_PROCESS(id), data);
  },

  async simulatePayment(data) {
    return this.post(APP_CONSTANTS.ENDPOINTS.PAYMENTS_SIMULATE, data);
  },

  async logout() {
    return this.post(APP_CONSTANTS.ENDPOINTS.AUTH_LOGOUT);
  },

  async request(url, options = {}) {
    const headers = new Headers(options.headers);
    headers.set('Accept', 'application/json');

    try {
      const response = await fetch(url, { ...options, credentials: 'include', headers });
      let json = null;
      const text = await response.text();
      if (text) {
        try { json = JSON.parse(text); } catch (_) { json = { message: text }; }
      } else {
        json = {};
      }

      if (!response.ok || json.success === false) {
        const error = new Error(json.message || `HTTP ${response.status}: Request failed`);
        error.errorCode = json.errorCode;
        throw error;
      }

      return json.data !== undefined ? json.data : json;
    } catch (err) {
      console.error(`[API Error] ${options.method || 'GET'} ${url}:`, err);
      throw err;
    }
  }
};
