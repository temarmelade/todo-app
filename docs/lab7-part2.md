# Лабораторная работа 7 (часть 2). Kubernetes: ConfigMap, Secret, probes, масштабирование и rolling update

**DevOps Essentials · Неделя 9**
**Студент:** Темирлан Асанов, группа COMSE-24

**Цель:** вынести настройки ToDo-backend в ConfigMap и Secret, добавить liveness/readiness probes, увеличить число реплик до трёх, обновить приложение до версии 1.1 без простоя и откатить неудачное обновление.

**Окружение:** macOS (Apple Silicon), Docker Desktop, minikube v1.37 (драйвер docker), kubectl. Продолжение [части 1](lab7-part1.md).

**Файлы работы:**

| Файл | Назначение |
|---|---|
| `k8s/configmap.yaml` | ConfigMap `todo-config`: `DB_HOST`, `DB_PORT`, `DB_NAME`, `LOG_LEVEL` |
| `k8s/secret.example.yaml` | шаблон Secret с `CHANGE_ME` вместо пароля |
| `k8s/backend.yaml` | итоговый Deployment: `envFrom`, readiness/liveness probes, `replicas: 3`, стратегия RollingUpdate, образ `todo-backend:1.1`, `requests.cpu: 100m`; Service типа NodePort |
| `lab/steps/` | промежуточные манифесты для шагов 3, 4 (в том числе со сломанной проверкой) и 6 |
| `lab/run-part2.sh` | скрипт, которым выполнялись шаги; полный вывод в `logs/part2.log` (в Git не попадает) |
| `.gitignore` | исключает `k8s/secret.yaml` и логи |

Настоящий Secret создавался командой `kubectl create secret generic`, поэтому пароль в Git не попал.

На macOS порт 5000 занят приёмником AirPlay, поэтому для `kubectl port-forward` использовался локальный порт 5050: `kubectl port-forward deployment/todo-backend 5050:5000`.

---

## Шаг 0. Подготовка

![Скриншот 1](screenshots/part2-1.png)

Deployment `todo-backend` из части 1 работает (`2/2`), Service типа NodePort `5000:32036/TCP`, оба Pod'а `Running`. Образ `todo-backend:1.0` есть в minikube. Запрос `curl -i http://localhost:5050/health` вернул `HTTP/1.1 200 OK` и `{"status":"ok"}`.

## Шаги 1–2. ConfigMap и Secret

![Скриншот 2](screenshots/part2-2.png)

`kubectl describe configmap todo-config` показывает четыре ключа: `DB_HOST=postgres`, `DB_NAME=todo`, `DB_PORT=5432`, `LOG_LEVEL=info`. Secret `todo-secret` хранит `DB_USER` и `DB_PASSWORD` в base64.

То, что base64 — это не шифрование, хорошо видно на `DB_USER`: `dG9kbw==` раскодируется в `todo` одной командой `base64 -d`. Пароль после раскодирования на скриншоте выглядит пустым: при вводе в него попали нажатия стрелок, то есть непечатаемые управляющие символы. В контейнер он передаётся так же, как и любое другое значение.

## Шаг 3. envFrom и эксперимент с rollout restart

![Скриншот 3](screenshots/part2-3.png)

После подключения `envFrom` все ключи ConfigMap и Secret появились в контейнере как переменные окружения (`DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `LOG_LEVEL`).

Эксперимент: `LOG_LEVEL` в ConfigMap заменён на `debug`, `kubectl apply` ответил `configmap/todo-config configured`, но в работающем контейнере осталось `LOG_LEVEL=info`. Только после `kubectl rollout restart deployment/todo-backend` новые Pod'ы прочитали `LOG_LEVEL=debug`: переменные окружения читаются один раз, при старте контейнера.

## Шаг 4. Liveness и readiness probes

![Скриншот 4](screenshots/part2-4.png)

`kubectl describe pod` показывает обе проверки:
- `Readiness: http-get http://:5000/health delay=0s period=5s`
- `Liveness: http-get http://:5000/health delay=5s period=10s`

Эксперимент со сломанной проверкой: readinessProbe переведена на `/wrong`. Новый Pod `todo-backend-67449fbb79-6wkjk` остался в состоянии `0/1 Running`, а в его Events появилось `Readiness probe failed: HTTP probe failed with statuscode: 404 (x5 over 25s)`. Два старых Pod'а (`665746d78d-2f7nj`, `665746d78d-lkbjz`) продолжали работать `1/1`: Deployment не убирает старую версию, пока новая не готова. После возврата пути `/health` обновление завершилось успешно.

## Шаг 5. Масштабирование

![Скриншот 5](screenshots/part2-5.png)

После `kubectl scale deployment/todo-backend --replicas=3` работают три Pod'а `Running 1/1` с адресами `10.244.0.13`, `10.244.0.14` и `10.244.0.16`. В EndpointSlice Service видны эти адреса. Ещё один адрес, `10.244.0.15`, принадлежит Pod'у от эксперимента с `/wrong`, который в этот момент ещё был в `Terminating`; трафик на него не идёт, потому что он не готов. Значение `replicas: 3` записано и в `k8s/backend.yaml`.

## Шаг 6. Rolling update и откат

![Скриншот 6](screenshots/part2-6.png)

В Deployment добавлена стратегия `RollingUpdate` с `maxSurge: 1, maxUnavailable: 0`. В `app/main.py` ответ `/health` изменён на `{"status": "ok", "version": "1.1"}`, образ `todo-backend:1.1` собран через `minikube image build`, старый образ 1.0 остался.

**Обновление до 1.1.** После `kubectl set image ... backend=todo-backend:1.1` у нового ReplicaSet `todo-backend-6cbb7d66b5` стало 3 Pod'а, у всех старых — 0. В истории появилась ревизия 7 с подписью `v1.1: версия в /health`, а `curl` вернул `{"status":"ok","version":"1.1"}`.

**Неудачное обновление до 9.9.** Новый Pod `todo-backend-857cf986f-pblpm` завис в `ImagePullBackOff`, а три Pod'а версии 1.1 (`6cbb7d66b5-7llqb`, `-kh2wt`, `-tl529`) продолжали работать: при `maxUnavailable: 0` старые Pod'ы не удаляются, пока новый не станет готовым. В истории появилась ревизия 8 `v9.9: несуществующий образ`.

**Откат.** `kubectl rollout undo` вернул предыдущую ревизию: в истории она теперь значится как ревизия 9 `v1.1: версия в /health`, а сломанный Pod удалён. kubectl предупредил, что Deployment создавался через `kubectl apply`, поэтому образ 1.1 сразу записан в `k8s/backend.yaml` и применён через `kubectl apply -f k8s/backend.yaml`.

Заодно в `tests/test_main.py` обновлён тест `test_health` под новый ответ `/health`, чтобы CI в GitHub Actions оставался зелёным.

## Бонус. HPA (выполнен частично)

Metrics Server включён (`minikube addons enable metrics-server`), контейнеру добавлен `requests.cpu: 100m`. `kubectl top pods` показал около `1m` CPU и `21Mi` памяти на Pod. HPA создан командой `kubectl autoscale deployment todo-backend --cpu=50% --min=2 --max=4`. Без нагрузки он, как и ожидалось, уменьшил число реплик с 3 до минимальных 2.

Под нагрузкой от `load-generator` (busybox, запрос `/health` каждые 10 мс) загрузка поднялась только до 3–4 % при цели 50 %, поэтому HPA число реплик не увеличил. Эндпоинт `/health` слишком лёгкий, и одного генератора недостаточно, чтобы загрузить Pod до 50 % от 100m. Скриншота 7 с ростом реплик нет. Для полного выполнения нужно запустить несколько генераторов одновременно или временно снизить цель, например `--cpu=5%`.

---

## Ответы на вопросы защиты

**1. Почему после изменения ConfigMap значение в контейнере не поменялось и что вы сделали?**
Переменные из `envFrom` подставляются в процесс один раз, при создании контейнера, и Kubernetes не меняет окружение уже запущенного процесса. Я выполнил `kubectl rollout restart deployment/todo-backend`: Deployment пересоздал Pod'ы, и новые контейнеры прочитали `LOG_LEVEL=debug`. ConfigMap, смонтированный как том, обновился бы сам с задержкой, а с переменными окружения так не работает.

**2. Почему Secret нельзя хранить в Git, если значения в нём закодированы base64?**
base64 — это обратимое кодирование без ключа, а не шифрование: `dG9kbw==` превращается в `todo` одной командой `base64 -d`. История Git хранится вечно, так что пароль останется в ней и после удаления файла. Поэтому в Git лежит только `secret.example.yaml` с `CHANGE_ME`, а настоящий Secret создаётся командой и исключён через `.gitignore`.

**3. Что произошло с Pod'ом, когда readinessProbe проверяла /wrong? Почему его не перезапустили?**
Проверка получала 404, поэтому Pod остался `Running`, но `0/1`: не готов, не включён в Service, трафик на него не шёл. Перезапуск контейнера — работа livenessProbe, а она проверяла `/health` и проходила; readiness только решает, отправлять ли трафик. Deployment не удалил старые Pod'ы, потому что новый так и не стал готовым.

**4. Почему при неудачном обновлении до 9.9 пользователи не заметили проблему?**
При `maxUnavailable: 0` Kubernetes не удаляет старый Pod, пока новый не станет готовым, а при `maxSurge: 1` создаёт только один лишний Pod. Новый Pod не смог скачать образ (`ImagePullBackOff`), поэтому все три Pod'а версии 1.1 продолжали обслуживать запросы через Service. `rollout undo` убрал сломанный ReplicaSet.

**5. Почему kubectl scale не добавил ревизию в rollout history, а kubectl set image добавил?**
Ревизия создаётся только при изменении шаблона Pod'а (`spec.template`), и каждой ревизии соответствует свой ReplicaSet. `kubectl scale` меняет только `spec.replicas`: текущий ReplicaSet просто запускает больше Pod'ов того же шаблона. `kubectl set image` меняет образ в шаблоне, поэтому Deployment создаёт новый ReplicaSet и новую ревизию.
