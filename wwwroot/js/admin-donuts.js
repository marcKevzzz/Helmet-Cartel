if (window.Chart) {
    for (const canvas of document.querySelectorAll('canvas[data-donut]')) {
        const labels = JSON.parse(canvas.dataset.labels);
        const values = JSON.parse(canvas.dataset.values);
        const formattedValues = JSON.parse(canvas.dataset.formattedValues);
        const colors = JSON.parse(canvas.dataset.colors);
        const total = values.reduce((sum, value) => sum + value, 0);
        const percent = new Intl.NumberFormat(document.documentElement.lang, { style: 'percent', maximumFractionDigits: 1 });
        const share = index => percent.format(values[index] / total);
        const sliceLabels = values.map((_, index) => {
            const label = document.createElement('span');
            const rgb = colors[index % colors.length].slice(1).match(/../g)
                .map(component => parseInt(component, 16) / 255)
                .map(value => value <= .04045 ? value / 12.92 : ((value + .055) / 1.055) ** 2.4);
            const luminance = .2126 * rgb[0] + .7152 * rgb[1] + .0722 * rgb[2];
            label.className = 'mvc-donut-slice-label';
            label.setAttribute('aria-hidden', 'true');
            label.style.color = luminance > .179 ? '#000' : '#fff';
            label.textContent = share(index);
            canvas.parentElement.append(label);
            return label;
        });
        const hint = document.createElement('div');
        hint.className = 'mvc-donut-tooltip';
        hint.hidden = true;
        hint.setAttribute('aria-hidden', 'true');
        const hintTitle = document.createElement('strong');
        const hintValue = document.createElement('span');
        hint.append(hintTitle, hintValue);
        canvas.parentElement.append(hint);
        const chart = new Chart(canvas, {
            type: 'doughnut',
            data: { labels, datasets: [{ data: values, backgroundColor: colors, borderColor: '#fff', borderWidth: 1, hoverOffset: 6 }] },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                cutout: '66%',
                layout: { padding: 8 },
                animation: false,
                plugins: {
                    legend: { display: false },
                    tooltip: {
                        enabled: false,
                        external({ tooltip }) {
                            const item = tooltip.dataPoints?.[0];
                            hint.hidden = !tooltip.opacity || !item;
                            if (hint.hidden) return;
                            hintTitle.textContent = labels[item.dataIndex];
                            hintValue.textContent = formattedValues[item.dataIndex] + ' (' + share(item.dataIndex) + ')';
                        }
                    }
                }
            },
            plugins: [{
                id: 'slicePercentages',
                afterDatasetsDraw(chart) {
                    chart.getDatasetMeta(0).data.forEach((arc, index) => {
                        const label = sliceLabels[index];
                        const { outerRadius, innerRadius, circumference } = arc;
                        const { x, y } = arc.getCenterPoint();
                        label.style.left = x + 'px';
                        label.style.top = y + 'px';
                        label.hidden = false;
                        label.hidden = circumference * (outerRadius + innerRadius) / 2 < label.offsetWidth + 6;
                    });
                }
            }]
        });

        const legend = document.querySelector('[data-donut-legend="' + canvas.id + '"]');
        for (const button of legend?.querySelectorAll('button') ?? []) {
            const index = Number(button.dataset.donutIndex);
            const update = active => {
                const elements = active ? [{ datasetIndex: 0, index }] : [];
                const point = active ? chart.getDatasetMeta(0).data[index].getCenterPoint() : { x: 0, y: 0 };
                chart.setActiveElements(elements);
                chart.tooltip.setActiveElements(elements, point);
                chart.update('none');
            };
            button.addEventListener('pointerenter', () => update(true));
            button.addEventListener('pointerleave', () => { if (document.activeElement !== button) update(false); });
            button.addEventListener('focus', () => update(true));
            button.addEventListener('blur', () => update(false));
            button.addEventListener('click', () => update(true));
            button.addEventListener('keydown', event => { if (event.key === 'Escape') update(false); });
        }
    }
}
