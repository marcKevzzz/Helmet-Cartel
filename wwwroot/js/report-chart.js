const dailySales = document.getElementById('mvcDailySalesChart');

if (dailySales && window.Chart) {
    const { labels, revenue, orders } = dailySales.dataset;
    new Chart(dailySales, {
        type: 'bar',
        data: {
            labels: JSON.parse(labels),
            datasets: [
                { type: 'line', label: 'Gross revenue (₱)', data: JSON.parse(revenue), yAxisID: 'revenue',
                    borderColor: '#17181a', backgroundColor: 'rgba(23,24,26,.09)', fill: true, tension: .3 },
                { label: 'Completed payments', data: JSON.parse(orders), yAxisID: 'orders', backgroundColor: '#aeb0b4' }
            ]
        },
        options: {
            responsive: true,
            maintainAspectRatio: false,
            plugins: { legend: { display: false } },
            interaction: { intersect: false, mode: 'index' },
            scales: {
                revenue: { axis: 'y', position: 'left', beginAtZero: true, ticks: { callback: value => '₱' + value.toLocaleString() } },
                orders: { axis: 'y', beginAtZero: true, position: 'right', grid: { drawOnChartArea: false }, ticks: { precision: 0 } }
            }
        }
    });
}
