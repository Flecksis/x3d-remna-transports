<h1 align="center">x3d-remna-transports</h1>
<p align="center">Добавь Hysteria2, gRPC и XHTTP к существующей ноде Remnawave с VLESS Reality.</p>
<p align="center">
  <a href="https://flecksis.github.io/x3d-remna-transports/"><strong>Открыть конвертер ↗</strong></a> ·
  <a href="#быстрый-старт">Быстрый старт</a> ·
  <a href="https://t.me/X3D_vpn_bot">Поддержать ↗</a>
</p>

![Главный экран конвертера Remnawave со схемой транспортов](assets/readme/converter.png)

**Установщик** готовит ноду, проверяет порты и настраивает обновление сертификата Hysteria2. **Конвертер** собирает JSON-профиль для панели Remnawave из домена и приватного ключа Reality. Ключ обрабатывается в браузере.

| Транспорт | Порт по умолчанию |
| --- | --- |
| VLESS TCP + Reality (базовый) | `443/tcp` |
| Hysteria2 | `443/udp` |
| VLESS gRPC + Reality | `8443/tcp` |
| VLESS XHTTP + Reality | `4443/tcp` |

## Быстрый старт

**Что нужно**

- Linux с `sudo` и `curl`, запущенный контейнер `remnanode` с VLESS Reality на `443/tcp`.
- Домен ноды и Nginx с PROXY protocol на сокете `/dev/shm/nginx.sock`. Сокет должен быть доступен в контейнере.
- Для Hysteria2 нужны действующий сертификат Let's Encrypt для домена, работающий cron и том `/dev/shm:/dev/shm`.

**1. Подготовь ноду.** Скачай установщик на сервер, запусти его и выбери транспорты. При сети Docker bridge заранее пробрось их порты в Compose. Скрипт откроет порты в активном UFW. В другом файрволе, включая файрвол провайдера, открой их вручную. [Открыть setup.sh на GitHub ↗](https://github.com/Flecksis/x3d-remna-transports/blob/main/setup.sh)

```bash
curl -fsSLo setup.sh https://raw.githubusercontent.com/Flecksis/x3d-remna-transports/main/setup.sh &&
  sudo bash setup.sh
```

**2. Собери профиль.** В конвертере введи домен и приватный ключ X25519 из **Config Profiles**, отметь те же транспорты и нажми **Конвертировать**. Если меняешь порты, выполни на сервере команду из блока **Команды для сервера**. Для Docker bridge сначала добавь показанные там пробросы. Затем скопируй JSON в профиль ноды. В Hosts Remnawave проверь новые порты. При настройке подключений используй Short ID и gRPC serviceName из результата.

![Конвертер с демонстрационным доменом edge.example.com и готовым JSON-профилем](assets/readme/profile.png)

<details>
<summary>Домен вручную и локальный запуск</summary>

- Явно указать домен можно командой `sudo bash setup.sh --domain edge.example.com`. Для нестандартного пути к конфигу Nginx задай `NGINX_CONF_PATHS`.
- Для локального конвертера нужен Node.js. Запусти `node preview.mjs` из корня проекта и открой [127.0.0.1:8080](http://127.0.0.1:8080/).
- Для GitHub Pages выбери **Settings → Pages → Deploy from a branch → main → /docs**. Переопределить ссылку в установщике можно через `CONVERTER_URL`.

</details>

> **Поддержать проект**
>
> Если пригодилось, можно помочь с оплатой серверов и разработкой, пополнив баланс в моём сервисе. [Поддержать автора через X3D VPN →](https://t.me/X3D_vpn_bot)

[Flecksis](https://flecksis-dev.site/) · [rkn-guard](https://github.com/Flecksis/rkn-guard)
