/*
 * BagsakAni admin: confirmation dialog + loading state for review forms.
 *
 * A submit button with data-confirm-title opens the shared <dialog id="ba-confirm">
 * (rendered once in admin/base_site.html) before its form is sent. Any button with
 * data-loading-label is disabled and relabelled ("Approving…") while the request
 * runs, and the form ignores further submits, so slow responses cannot cause a
 * double approval or rejection. Without JavaScript the forms still work.
 */
(function () {
  'use strict';

  var dialog = null;

  function openConfirm(button) {
    dialog = dialog || document.getElementById('ba-confirm');
    if (!dialog || typeof dialog.showModal !== 'function') {
      // Very old browser: fall back to the native confirm box.
      return Promise.resolve(window.confirm(button.dataset.confirmTitle + '\n\n' + (button.dataset.confirmBody || '')));
    }
    var tone = button.dataset.confirmTone === 'reject' ? 'reject' : 'accept';
    var ok = document.getElementById('ba-confirm-ok');
    document.getElementById('ba-confirm-title').textContent = button.dataset.confirmTitle;
    document.getElementById('ba-confirm-body').textContent = button.dataset.confirmBody || '';
    ok.className = 'ba-btn btn-' + tone;
    ok.innerHTML = '';
    var icon = document.createElement('span');
    icon.setAttribute('aria-hidden', 'true');
    icon.textContent = tone === 'reject' ? '✕' : '✓';
    ok.appendChild(icon);
    ok.appendChild(document.createTextNode(' ' + (button.dataset.confirmLabel || 'Confirm')));

    return new Promise(function (resolve) {
      dialog.addEventListener('close', function onClose() {
        dialog.removeEventListener('close', onClose);
        resolve(dialog.returnValue === 'confirm');
      });
      dialog.returnValue = '';
      dialog.showModal();
    });
  }

  function setLoading(form, submitter) {
    form.querySelectorAll('button[type="submit"], input[type="submit"]').forEach(function (btn) {
      btn.disabled = true;
    });
    form.querySelectorAll('a.ba-btn').forEach(function (link) {
      link.setAttribute('aria-disabled', 'true');
      link.style.pointerEvents = 'none';
    });
    if (submitter && submitter.dataset.loadingLabel) {
      var label = submitter.querySelector('.ba-btn-label');
      if (label) {
        if (!submitter.dataset.originalLabel) submitter.dataset.originalLabel = label.textContent;
        label.textContent = submitter.dataset.loadingLabel;
      }
      submitter.classList.add('is-loading');
      submitter.setAttribute('aria-busy', 'true');
    }
  }

  function reset(form) {
    delete form.dataset.baSubmitting;
    delete form.dataset.baConfirmed;
    form.querySelectorAll('button[type="submit"], input[type="submit"]').forEach(function (btn) {
      btn.disabled = false;
      btn.classList.remove('is-loading');
      btn.removeAttribute('aria-busy');
      var label = btn.querySelector('.ba-btn-label');
      if (label && btn.dataset.originalLabel) label.textContent = btn.dataset.originalLabel;
    });
    form.querySelectorAll('a.ba-btn').forEach(function (link) {
      link.removeAttribute('aria-disabled');
      link.style.pointerEvents = '';
    });
  }

  document.addEventListener('submit', function (event) {
    var form = event.target;
    if (!form.classList || !form.classList.contains('ba-review-form')) return;
    var submitter = event.submitter || form.querySelector('button[type="submit"]');

    // Already sending: swallow repeat clicks / Enter presses.
    if (form.dataset.baSubmitting === '1') {
      event.preventDefault();
      return;
    }

    // The browser has already checked required fields (e.g. the reason)
    // before this event, so the dialog only opens for a complete form.
    if (submitter && submitter.dataset.confirmTitle && form.dataset.baConfirmed !== '1') {
      event.preventDefault();
      openConfirm(submitter).then(function (confirmed) {
        if (!confirmed) return;
        form.dataset.baConfirmed = '1';
        if (typeof form.requestSubmit === 'function') form.requestSubmit(submitter);
        else { form.dataset.baSubmitting = '1'; setLoading(form, submitter); form.submit(); }
      });
      return;
    }

    form.dataset.baSubmitting = '1';
    // Disable after this tick so the clicked button is still part of the request.
    window.setTimeout(function () { setLoading(form, submitter); }, 0);
  });

  // Coming back with the Back button (bfcache) must not leave buttons stuck
  // on "Approving…".
  window.addEventListener('pageshow', function (event) {
    if (!event.persisted) return;
    document.querySelectorAll('form.ba-review-form').forEach(reset);
  });
})();
