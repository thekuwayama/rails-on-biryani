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
| Rails | 8.2.0.alpha（main の [`8358db3`](https://github.com/rails/rails/commit/8358db30ebe72d09b6ac878a0f28ef06fb1e1228)） | - |
| biryani | 0.0.17 より後の main（[`b9d65cd`](https://github.com/thekuwayama/biryani/commit/b9d65cd)） | HTTP/2 サーバー |
| Rack | main の [`9ea4721`](https://github.com/rack/rack/commit/9ea4721aa55ca62e02f2083ffa1e3a1a2cea730e) | - |
| sqlite3（gem） | 2.11.0（SQLite 3.55.0） | データベース |
| ractor-dispatch | 0.3.0 | Rails（Active Support）の依存 |
| nginx | 1.31.8 | biryani は HTTP/2 のみサポート。Web ブラウザは h2c をサポートしていないため、SSL 終端が必要 |
| [mkcert](https://github.com/FiloSottile/mkcert) | 1.4.4 | `localhost` の証明書を作成 |


## 素の Rails アプリに加えた変更

biryani で動かすために必要な変更は次の通りです。

| ファイル | 変更 | 役割 |
|---|---|---|
| `Gemfile` | 更新 | Rails、Rack、biryani のバージョンを指定 |
| `lib/rackup/handler/biryani.rb` | 追加 | `bin/rails server -u biryani` で起動可能にする |
| `lib/rackup/handler/biryani/railtie.rb` | 追加 | biryani で起動したときだけ、設定を Ractor 向けに切り替える |
| `config/initializers/ractor_*.rb` | 追加 | Ractor に未対応な部分を補う |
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
