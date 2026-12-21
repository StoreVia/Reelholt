const preview = document.querySelector('#preview')
const views = document.querySelectorAll('[data-view]')

for (const view of views) {
  view.addEventListener('toggle', () => {
    if (!view.open) return
    for (const other of views) {
      if (other !== view) other.open = false
    }
    preview.src = 'assets/' + view.dataset.view + '.png'
    preview.alt = view.querySelector('summary').textContent + ' in Reelholt'
  })
}

async function showRelease() {
  const response = await fetch('https://api.github.com/repos/StoreVia/Reelholt/releases/latest')
  if (!response.ok) return
  const release = await response.json()
  const image = release.assets.find(asset => /^Reelholt-[0-9.]+-arm64\.dmg$/.test(asset.name))
  if (!image || !image.browser_download_url.startsWith('https://github.com/StoreVia/Reelholt/releases/download/')) return
  for (const link of document.querySelectorAll('.download, .download-link')) link.href = image.browser_download_url
  document.querySelector('#release').textContent = release.tag_name + ' · ' + (image.size / 1048576).toFixed(1) + ' MB'
}

showRelease().catch(() => {})
