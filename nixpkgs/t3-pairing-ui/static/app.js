// T3 pairing page — same-origin only. Relative URLs keep the page working
// under the proxy's /pairing/ prefix; textContent everywhere, never innerHTML.
const form = document.getElementById('mint-form');
const statusEl = document.getElementById('status');
const result = document.getElementById('result');
const link = document.getElementById('pair-link');
const copy = document.getElementById('copy');

form.addEventListener('submit', async (event) => {
  event.preventDefault();
  const button = document.getElementById('mint');
  button.disabled = true;
  result.hidden = true;
  statusEl.textContent = 'Creating a one-time pairing link…';
  try {
    const response = await fetch('mint', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-Requested-With': 't3-pairing'
      },
      body: JSON.stringify({ label: document.getElementById('label').value })
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || 'Pairing failed');
    link.href = data.pairUrl;
    link.textContent = data.pairUrl;
    document.getElementById('expiry').textContent = data.expiresAt;
    document.getElementById('token').textContent = data.credential;
    result.hidden = false;
    statusEl.textContent = 'Created. Use the link before it expires.';
  } catch (error) {
    statusEl.textContent = error.message;
  } finally {
    button.disabled = false;
  }
});

copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(link.href);
    statusEl.textContent = 'Pairing link copied.';
  } catch {
    statusEl.textContent = 'Copy failed — select the link manually.';
  }
});
