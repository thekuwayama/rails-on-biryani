# rails-on-biryani

[biryani](https://github.com/thekuwayama/biryani) で Rails を動かすサンプルです。
アプリは [Rails Tutorial](https://railstutorial.jp/) 2 章の `toy_app` です。

```mermaid
flowchart LR
  browser["ブラウザ"] -->|"HTTP/2 + TLS"| nginx["nginx :4433"]
  nginx -->|"TLS なしの HTTP/2"| biryani["biryani :8888"]
  biryani -->|"Rack"| rails["Rails"]
```


## 前提

次のバージョンで動作を確認しています。

| | バージョン | 用途・依存 |
|---|---|---|
| Ruby | 4.1.0 | - |
| Rails | 8.2.0.alpha [`8358db3`](https://github.com/rails/rails/commit/8358db30ebe72d09b6ac878a0f28ef06fb1e1228) | アプリを Ractor で動かすのに必要な `Rails::Application#ractorize!` が未リリースのため、開発版を使用 |
| biryani | 0.0.18 | HTTP/2 サーバー |
| Rack | [`9ea4721`](https://github.com/rack/rack/commit/9ea4721aa55ca62e02f2083ffa1e3a1a2cea730e) | Rails を Ractor で動かすのに必要な `rack/ractorize` が未リリースのため、開発版を使用 |
| sqlite3 | 2.11.0 | データベース（SQLite）の gem |
| ractor-dispatch | 0.3.0 | Rails（Active Support）の依存 |
| nginx | 1.31.8 | biryani は HTTP/2 のみサポート。Web ブラウザは h2c をサポートしていないため、SSL 終端が必要 |
| [mkcert](https://github.com/FiloSottile/mkcert) | 1.4.4 | `localhost` の証明書を作成 |


## 素の Rails アプリに加えた変更

ここでの「素の Rails アプリ」は、`rails new` と `rails generate scaffold` で作った `toy_app` を指します。

このアプリは、そのままでは biryani で動きません。biryani はリクエストを Ractor で処理しますが、Rails と周辺 gem の Ractor 対応がまだ途中のためです。
そこで、Rack と biryani をつなぐアダプタに加えて、Ractor 対応の不足を補うコードを追加しています。

| ファイル | 変更 | 役割 |
|---|---|---|
| `Gemfile` | 更新 | Rails、Rack、biryani のバージョンを指定 |
| `lib/rackup/handler/biryani.rb` | 追加 | biryani を Rack のインターフェースで動かすためのアダプタ。biryani のリクエスト・レスポンスと Rack の形式を相互に変換し、`bin/rails server -u biryani` で起動可能にする |
| `lib/rackup/handler/biryani/railtie.rb` | 追加 | Rails の標準の logger と Solid Cache は Ractor 間で共有できない。Action Cable は WebSocket を必要とするため、biryani で起動したときだけ設定を切り替える必要がある（logger は Ractor 対応のものに変更、キャッシュと Action Cable は無効）。<br /><br />また、アプリは起動時に freeze され、以後は値を書き込めないため、Propshaft と importmap-rails が初回利用時に保存する値を先に作っておく |
| `config/initializers/ractor_db_dispatch.rb` | 追加 | Rails は全 Ractor の DB 操作を main Ractor の 1 本の Thread で実行するため、同時に書き込むとデッドロックする（[#1](https://github.com/thekuwayama/rails-on-biryani/issues/1)）。DB 接続ごとに Thread を分けて回避する |
| `config/initializers/ractor_templates.rb` | 追加 | Ractor は別の Ractor が作ったクラスにメソッドを定義できないため、リクエストを処理する Ractor ではテンプレートをコンパイルできない（[rails/rails#58736](https://github.com/rails/rails/issues/58736)）。main Ractor でコンパイルし、結果を全 Ractor で共有する |
| `config/initializers/ractor_i18n.rb` | 追加 | i18n の設定はクラス変数にあり、main 以外の Ractor から読めない。起動時に設定と翻訳をコピーして freeze し、main 以外の Ractor にはそれを読ませる |
| `config/initializers/ractor_gems.rb` | 追加 | Active Record は属性メソッドを初回利用時に Mutex を使って定義し、jbuilder と useragent は変更可能なオブジェクトを定数などに持つため、main 以外の Ractor で動かない。起動時に属性メソッドを定義し、オブジェクトを freeze しておく |
| `nginx/nginx.conf` | 追加 | nginx の設定 |


## 手順

### 1. 準備

Ruby 4.1.0 のほかに、Node.js、yarn、nginx、mkcert を使います。macOS では Homebrew で入ります。

```sh
brew install node yarn nginx mkcert
```

```sh
git clone https://github.com/thekuwayama/rails-on-biryani.git
cd rails-on-biryani
bundle install
```

### 2. 証明書作成

```sh
mkcert -install
mkdir -p nginx/fixtures
mkcert -cert-file nginx/fixtures/server.crt -key-file nginx/fixtures/server.key localhost
```

### 3. Rails 起動

```sh
export SECRET_KEY_BASE=$(bin/rails secret)
export RAILS_ENV=production
bin/rails db:prepare
bin/rails assets:precompile
bin/rails server -u biryani -b 127.0.0.1 -p 8888
```

### 4. nginx 起動

```sh
nginx -p "$PWD/nginx" -c nginx.conf -g 'daemon off; pid /dev/null; error_log stderr;'
```

### 5. 動作確認

https://localhost:4433/users
