document.getElementById('year').textContent = new Date().getFullYear();

document.querySelectorAll('.gallery-tab').forEach(function (tab) {
  tab.addEventListener('click', function () {
    document.querySelectorAll('.gallery-tab').forEach(function (t) { t.classList.remove('active'); });
    document.querySelectorAll('.gallery-shot').forEach(function (s) { s.classList.remove('active'); });
    tab.classList.add('active');
    document.getElementById(tab.dataset.target).classList.add('active');
  });
});
