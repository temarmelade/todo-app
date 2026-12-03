# Лабораторная работа 7 (часть 1). ToDo backend в minikube

**DevOps Essentials · Неделя 8**
**Студент:** Темирлан Асанов, группа COMSE-24

**Цель:** развернуть backend ToDo-приложения в локальном кластере minikube через Deployment и Service и убедиться, что Kubernetes сам восстанавливает удалённые Pod'ы.

**Окружение:** macOS (Apple Silicon), Docker Desktop, minikube v1.37 (драйвер docker), kubectl.

**Файлы работы:**

| Файл | Назначение |
|---|---|
| `k8s/pod.yaml` | Pod `nginx-test` без Deployment (задание 2) |
| `lab/steps/part1-backend.yaml` | Deployment `todo-backend` (2 реплики) и Service типа NodePort в том виде, как их применяли в задании 3 |
| `k8s/backend.yaml` | тот же Deployment и Service, итоговая версия после части 2 |
| `lab/run-part1.sh` | скрипт, которым выполнялись задания; полный вывод в `logs/part1.log` (в Git не попадает) |

---

## Задание 1. Запуск minikube и знакомство с кластером

![Скриншот 1](screenshots/part1-1.png)

`minikube status` показывает, что host, kubelet и apiserver в состоянии `Running`. Узел `minikube` в состоянии `Ready`, Kubernetes v1.37.0, внутренний IP `192.168.49.2`. В `kube-system` работают 8 системных Pod'ов.

**Сколько узлов в кластере?**
Один узел, `minikube`, с ролью `control-plane`: он одновременно управляет кластером и запускает рабочие Pod'ы.

**2–3 компонента control plane из списка kube-system:**
- `kube-apiserver-minikube` — API кластера, через него работает kubectl.
- `etcd-minikube` — хранилище состояния кластера.
- `kube-scheduler-minikube` — выбирает узел для нового Pod'а.
- `kube-controller-manager-minikube` — контроллеры, которые приводят кластер к желаемому состоянию.

## Задание 2. Pod без Deployment

![Скриншот 2](screenshots/part1-2.png)

Pod `nginx-test` создан из `k8s/pod.yaml`. В Events видно `Scheduled → Pulling → Pulled → Created → Started`, образ `nginx:1.27` скачивался около 17 секунд. После `kubectl delete pod nginx-test` команда `kubectl get pods` выводит `No resources found`.

**Появился ли Pod снова после удаления? Почему?**
Нет. Pod создан напрямую, и его не отслеживает ни один контроллер (ни Deployment, ни ReplicaSet), поэтому пересоздавать его некому.

## Задание 3. Backend в Kubernetes: Deployment + Service

![Скриншот 3](screenshots/part1-3.png)

Образ собран командой `docker build -t todo-backend:1.0 .` и загружен в кластер через `minikube image load`. `kubectl get all` показывает Deployment `todo-backend` в состоянии `2/2`, ReplicaSet `todo-backend-5868775c7`, два Pod'а `Running` и Service типа NodePort `5000:32036/TCP`.

![Скриншот 4](screenshots/part1-4.png)

`minikube service todo-backend --url` выдал адрес `http://127.0.0.1:55496`. На запрос `/health` backend отвечает `{"status":"ok"}`, это видно и в браузере, и в ответе `curl` с кодом `200 OK`.

## Задание 4. Самовосстановление

![Скриншот 5](screenshots/part1-5.png)

Под `kubectl get pods -w` удалён Pod `todo-backend-5868775c7-jw7rv`. Он перешёл в `Terminating`, и в ту же секунду ReplicaSet создал новый Pod `todo-backend-5868775c7-jzj7h`, который прошёл `Pending → ContainerCreating → Running` примерно за секунду. В итоге снова два Pod'а `Running`.

Старый Pod около 30 секунд был в `Terminating`, а затем показал `Error`. Учебный Flask не обрабатывает сигнал SIGTERM, поэтому Kubernetes завершил его принудительно по истечении 30 секунд ожидания. На работу сервиса это не повлияло.

**Совпадает ли имя нового Pod'а со старым?**
Нет. Общая часть `todo-backend-5868775c7` — это имя Deployment и хеш ReplicaSet, а случайный суффикс другой: `jzj7h` вместо `jw7rv`. Это новый Pod.

**Кто создал новый Pod и почему? В чём отличие от задания 2?**
Pod создал контроллер ReplicaSet, которым управляет Deployment. В нём записано `replicas: 2`, а после удаления остался 1 Pod, поэтому контроллер создал недостающий. В задании 2 у Pod'а не было владельца-контроллера, поэтому его никто не восстановил.

---

## Ответы на вопросы защиты

**1. Чем Pod отличается от Deployment?**
Pod — минимальная единица запуска: один или несколько контейнеров с общей сетью и томами. Сам по себе он не восстанавливается и не масштабируется. Deployment описывает желаемое состояние (образ, число реплик) и через ReplicaSet поддерживает нужное число Pod'ов, пересоздаёт упавшие и выполняет обновления с откатом.

**2. Зачем нужен Service, если у каждого Pod'а есть свой IP?**
Pod'ы временные: в задании 4 новый Pod получил новый IP. Service даёт постоянный IP и DNS-имя (`todo-backend`) и распределяет трафик между текущими Pod'ами. Тип NodePort вдобавок открывает доступ снаружи кластера (порт 32036).

**3. Как Service узнаёт, на какие Pod'ы отправлять трафик?**
По меткам: в `spec.selector` указано `app: todo-backend`, и трафик идёт на все готовые Pod'ы с такой меткой. Их адреса Kubernetes автоматически записывает в EndpointSlice этого Service.

**4. Зачем в манифесте `imagePullPolicy: IfNotPresent`?**
Образ `todo-backend:1.0` собран локально и загружен в minikube, в Docker Hub его нет. С `IfNotPresent` kubelet берёт образ, уже лежащий на узле, и не пытается скачать его из реестра, иначе Pod упал бы с `ErrImagePull`. Для тега `latest` по умолчанию стоит `Always`, поэтому политику лучше указывать явно.
