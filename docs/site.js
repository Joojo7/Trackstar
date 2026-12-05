// Progressive enhancement: commands and navigation work without JavaScript.
const copyStatus = document.querySelector('.copy-status');
document.querySelectorAll('[data-copy]').forEach((button) => {
  if (!navigator.clipboard?.writeText) return;
  button.hidden = false;
  button.addEventListener('click', async () => {
    const code = document.getElementById(button.dataset.copy);
    try {
      await navigator.clipboard.writeText(code.textContent.trim());
      copyStatus.textContent = 'Command copied.';
    } catch {
      copyStatus.textContent = 'Select the command to copy it manually.';
    }
  });
});

// Without JavaScript, all feature groups remain readable in document order.
const featureSection = document.querySelector('.features');
const featureTabs = document.querySelector('.feature-tabs');
if (featureSection && featureTabs) {
  const tabs = [...featureTabs.querySelectorAll('button')];
  const panels = tabs.map((tab) => document.getElementById(tab.getAttribute('aria-controls')));
  function selectFeature(index, focus = false) {
    tabs.forEach((tab, i) => {
      tab.setAttribute('aria-selected', String(i === index));
      tab.tabIndex = i === index ? 0 : -1;
      panels[i].hidden = i !== index;
    });
    if (focus) tabs[index].focus();
  }
  tabs.forEach((tab, index) => {
    tab.setAttribute('role', 'tab');
    panels[index].setAttribute('role', 'tabpanel');
    panels[index].setAttribute('aria-labelledby', tab.id);
    panels[index].tabIndex = 0;
    tab.addEventListener('click', () => selectFeature(index));
    tab.addEventListener('keydown', (event) => {
      let next;
      if (event.key === 'ArrowRight') next = (index + 1) % tabs.length;
      if (event.key === 'ArrowLeft') next = (index + tabs.length - 1) % tabs.length;
      if (event.key === 'Home') next = 0;
      if (event.key === 'End') next = tabs.length - 1;
      if (next !== undefined) {
        event.preventDefault();
        selectFeature(next, true);
      }
    });
  });
  function selectLinkedPanel() {
    const index = panels.findIndex((panel) => `#${panel.id}` === location.hash);
    if (index !== -1) selectFeature(index);
  }
  selectFeature(0);
  selectLinkedPanel();
  window.addEventListener('hashchange', selectLinkedPanel);
  featureTabs.setAttribute('role', 'tablist');
  featureTabs.hidden = false;
  featureSection.classList.add('enhanced');
}
