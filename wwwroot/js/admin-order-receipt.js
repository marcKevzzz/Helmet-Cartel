import { renderReceipt } from '/Scripts/receipt.js';

const trigger = document.getElementById('mvc-view-receipt');
const documentBody = document.getElementById('mvc-receipt-document');
trigger.addEventListener('click', async () => {
    documentBody.textContent = 'Loading receipt…';
    try {
        const response = await fetch('/api/v1/orders/' + encodeURIComponent(trigger.dataset.orderId));
        if (!response.ok) throw new Error('Unable to load receipt.');
        const { data } = await response.json();
        if (!data) throw new Error('Order was not found.');
        documentBody.innerHTML = renderReceipt(data);
    } catch {
        documentBody.textContent = 'Unable to load the receipt. Close this window and try again.';
    }
});
