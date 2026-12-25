(function () {
  var count = 0;
  var countEl = document.getElementById('count');
  document.getElementById('increment').addEventListener('click', function () {
    count += 1;
    countEl.textContent = String(count);
  });

  var messageEl = document.getElementById('message');
  document.getElementById('greet-form').addEventListener('submit', function (e) {
    e.preventDefault();
    var name = document.getElementById('name').value.trim();
    messageEl.textContent = name ? 'こんにちは、' + name + 'さん' : '名前を入力してください';
  });
})();
