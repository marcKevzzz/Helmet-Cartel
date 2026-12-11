document.querySelectorAll('form[data-mvc-api]').forEach(form => {
    form.addEventListener('submit', async event => {
        event.preventDefault();
        const button = event.submitter;
        const output = form.elements.namedItem('saveStatus') || form.querySelector('output');
        const formData = new FormData(form, button);
        const payload = Object.fromEntries(formData);
        const uploadTarget = form.dataset.uploadTarget;
        for (const field of form.elements) {
            if (!field.matches('input[type=number], [data-number]')) continue;
            if (field.value !== "") payload[field.name] = Number(field.value);
        }
        for (const field of form.querySelectorAll('input[type=checkbox]')) payload[field.name] = field.checked;
        for (const field of form.elements) {
            if (field.matches('input[type=date]') && field.value === '') payload[field.name] = null;
        }
        button.disabled = true;
        output.textContent = '';
        try {
            const response = await fetch(form.dataset.mvcApi, {
                method: form.dataset.method,
                headers: uploadTarget ? undefined : { 'Content-Type': 'application/json' },
                body: form.dataset.method === 'DELETE' ? undefined : uploadTarget ? formData : JSON.stringify(payload)
            });
            const result = await response.json().catch(() => null);
            if (!response.ok || result?.success === false) {
                output.textContent = result?.message || result?.title || (typeof result === 'string' ? result : 'Unable to save changes.');
                return;
            }
            if (uploadTarget) {
                document.getElementById(uploadTarget).value = result.data.imageUrl;
                output.textContent = 'Image uploaded. Save the product to use it.';
                return;
            }
            if (form.dataset.createdUrl) {
                const id = result?.data?.[0]?.Id ?? result?.data?.[0]?.id;
                location.assign(Number.isInteger(id) ? form.dataset.createdUrl + id : '/Admin/Catalog');
                return;
            }
            if (form.dataset.redirect) {
                location.assign(form.dataset.redirect);
                return;
            }
            location.reload();
        } catch {
            output.textContent = 'Connection interrupted. Check the current state before retrying.';
        } finally {
            button.disabled = false;
        }
    });
});

const initialDialog = document.querySelector('dialog[data-open-on-load="true"]');
if (initialDialog) {
    const url = new URL(location.href);
    url.searchParams.delete('action');
    history.replaceState(null, '', url);
    initialDialog.showModal();
}

document.addEventListener('click', event => {
    const trigger = event.target.closest('[data-open-dialog], [data-close-dialog]');
    if (!trigger) return;
    if (trigger.hasAttribute('data-close-dialog')) {
        trigger.closest('dialog')?.close();
    } else {
        const dialog = document.getElementById(trigger.dataset.openDialog);
        if (!dialog) return;
        if (trigger.dataset.previewUrl) {
            const frame = dialog.querySelector('iframe');
            frame.src = trigger.dataset.previewUrl;
            dialog.addEventListener('close', () => frame.removeAttribute('src'), { once: true });
        }
        dialog.showModal();
    }
});

const editorNav = document.querySelector('[data-admin-sections]');
if (editorNav) {
    const links = Array.from(editorNav.querySelectorAll('a'));
    const updateSections = () => {
        const selected = links.find(link => link.hash === location.hash) ?? links[0];
        for (const link of links) {
            const active = link === selected;
            link.classList.toggle('active', active);
            if (active) link.setAttribute('aria-current', 'location');
            else link.removeAttribute('aria-current');
            document.querySelector(link.hash).hidden = !active;
        }
    };
    editorNav.addEventListener('click', event => {
        const link = event.target.closest('a');
        if (!links.includes(link)) return;
        event.preventDefault();
        history.replaceState(null, '', link.hash);
        updateSections();
    });
    window.addEventListener('hashchange', updateSections);
    updateSections();
}

for (const form of document.querySelectorAll('[data-submit-on-filter-change]')) {
    form.addEventListener('change', event => {
        if (event.target.matches('select')) form.requestSubmit();
    });
}

document.addEventListener('invalid', event => {
    const panel = event.target.closest('.admin-wizard-page section[hidden]');
    if (panel && event.target.form?.id === 'helmet-model-form') {
        document.querySelector('[data-admin-sections] a[href="#' + panel.id + '"]')?.click();
    }
}, true);
