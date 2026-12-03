#!/usr/bin/env bash
# Лабораторная 7 (часть 2): ConfigMap, Secret, probes, scale, rolling update, HPA.
# Запуск из корня репозитория todo-app (после части 1):
#   bash lab/run-part2.sh            # шаги 0–6
#   bash lab/run-part2.sh --bonus    # шаги 0–6 + HPA
# На каждой паузе сделайте скриншот терминала и нажмите Enter.
# Весь вывод дополнительно пишется в logs/part2.log.

set -u
cd "$(dirname "$0")/.."
mkdir -p logs
exec > >(tee -a logs/part2.log) 2>&1

APP=todo-backend
SEL="-l app=$APP"
STEPS=lab/steps
PROMPT="$(whoami)@$(hostname -s) todo-app %"

say()   { printf '\n\033[1;36m=== %s ===\033[0m\n' "$*"; }
run()   { printf '\033[1;32m%s\033[0m \033[1;33m%s\033[0m\n' "$PROMPT" "$*"; eval "$@"; }
shot()  { printf '\n\033[1;35m>>> СКРИНШОТ %s. Сделайте снимок и нажмите Enter...\033[0m' "$1"; read -r _; }

# ---------- Проверка окружения ----------
command -v minikube >/dev/null || { echo "minikube не установлен: brew install minikube"; exit 1; }
command -v kubectl  >/dev/null || { echo "kubectl не установлен: brew install kubectl"; exit 1; }
docker info >/dev/null 2>&1   || { echo "Docker не запущен: откройте Docker Desktop (open -a Docker) и подождите"; exit 1; }
if ! minikube status >/dev/null 2>&1; then
  echo "Кластер не запущен — выполняю minikube start --driver=docker"
  minikube start --driver=docker || exit 1
fi
kubectl get nodes >/dev/null 2>&1 || { echo "kubectl не видит кластер: kubectl config use-context minikube"; exit 1; }

# ---------- Шаг 0 ----------
say "Шаг 0. Подготовка"
run minikube status
if ! minikube image ls | grep -q "$APP:1.0"; then
  run minikube image build -t $APP:1.0 .
fi
run "minikube image ls | grep todo"
if ! kubectl get deployment $APP >/dev/null 2>&1; then
  echo "Deployment из части 1 не найден — создаю его из $STEPS/part1-backend.yaml"
  run kubectl apply -f $STEPS/part1-backend.yaml
  run kubectl rollout status deployment/$APP
fi
run kubectl get deployment,service $APP
run kubectl get pods $SEL
kubectl port-forward deployment/$APP 5050:5000 >/dev/null 2>&1 &
PF=$!; sleep 3
run curl -i http://localhost:5050/health
kill $PF 2>/dev/null
shot 1

# ---------- Шаг 1 ----------
say "Шаг 1. ConfigMap"
run kubectl apply -f k8s/configmap.yaml
run kubectl get configmap todo-config
run kubectl describe configmap todo-config

# ---------- Шаг 2 ----------
say "Шаг 2. Secret"
if ! kubectl get secret todo-secret >/dev/null 2>&1; then
  printf 'Введите пароль для DB_PASSWORD (не отображается): '
  read -rs DBPASS; echo
  kubectl create secret generic todo-secret \
    --from-literal=DB_USER=todo \
    --from-literal=DB_PASSWORD="$DBPASS"
  unset DBPASS
fi
run kubectl get secret todo-secret -o yaml
run "kubectl get secret todo-secret -o jsonpath='{.data.DB_PASSWORD}' | base64 -d; echo"
shot 2

# ---------- Шаг 3 ----------
say "Шаг 3. envFrom: ConfigMap + Secret в Deployment"
run kubectl apply -f $STEPS/step3-envfrom.yaml
run kubectl rollout status deployment/$APP
say "env ДО изменения ConfigMap"
run "kubectl exec deploy/$APP -- env | grep -E 'DB_|LOG_LEVEL'"

say "Эксперимент: LOG_LEVEL=debug"
sed 's/LOG_LEVEL: "info"/LOG_LEVEL: "debug"/' k8s/configmap.yaml | kubectl apply -f -
run "kubectl exec deploy/$APP -- env | grep LOG_LEVEL   # всё ещё info"
run kubectl rollout restart deployment/$APP
run kubectl rollout status deployment/$APP
say "env ПОСЛЕ rollout restart"
run "kubectl exec deploy/$APP -- env | grep LOG_LEVEL   # теперь debug"
shot 3
kubectl apply -f k8s/configmap.yaml >/dev/null   # вернуть info, как в файле

# ---------- Шаг 4 ----------
say "Шаг 4. Liveness и readiness probes"
run kubectl apply -f $STEPS/step4-probes.yaml
run kubectl rollout status deployment/$APP
run kubectl get pods $SEL
run "kubectl describe pod $SEL | grep -E 'Liveness|Readiness'"

say "Эксперимент: readinessProbe на /wrong"
run kubectl apply -f $STEPS/step4-wrong-probe.yaml
echo "Ждём 25 секунд, пока проверка несколько раз провалится..."; sleep 25
run kubectl get pods $SEL
BAD=$(kubectl get pods $SEL -o jsonpath='{range .items[?(@.status.containerStatuses[0].ready==false)]}{.metadata.name}{"\n"}{end}' | head -1)
if [ -n "$BAD" ]; then
  run "kubectl describe pod $BAD | grep -i 'readiness probe failed'"
fi
shot 4
run kubectl apply -f $STEPS/step4-probes.yaml
run kubectl rollout status deployment/$APP

# ---------- Шаг 5 ----------
say "Шаг 5. Масштабирование до 3 реплик"
run kubectl scale deployment/$APP --replicas=3
run kubectl rollout status deployment/$APP
run kubectl get pods $SEL -o wide
run kubectl get endpointslices -l kubernetes.io/service-name=$APP
shot 5

# ---------- Шаг 6 ----------
say "Шаг 6. Стратегия RollingUpdate"
run kubectl apply -f $STEPS/step6-strategy.yaml
run kubectl rollout status deployment/$APP
kubectl annotate deployment/$APP --overwrite kubernetes.io/change-cause="v1.0: ConfigMap, Secret, probes, 3 реплики" >/dev/null

say "Сборка версии 1.1"
if ! grep -q 'version="1.1"' app/main.py; then
  perl -pi -e 's/return jsonify\(status="ok"\)/return jsonify(status="ok", version="1.1")/' app/main.py
fi
run "grep -n 'jsonify(status' app/main.py"
run minikube image build -t $APP:1.1 .
run "minikube image ls | grep todo   # должны быть 1.0 и 1.1"

say "Rolling update до 1.1"
run kubectl set image deployment/$APP backend=$APP:1.1
run kubectl annotate deployment/$APP --overwrite kubernetes.io/change-cause=\"v1.1: версия в /health\"
run kubectl rollout status deployment/$APP
run kubectl get replicasets $SEL
run kubectl rollout history deployment/$APP
kubectl port-forward deployment/$APP 5050:5000 >/dev/null 2>&1 &
PF=$!; sleep 3
run curl -s http://localhost:5050/health; echo
kill $PF 2>/dev/null

say "Неудачное обновление до 9.9"
run kubectl set image deployment/$APP backend=$APP:9.9
run kubectl annotate deployment/$APP --overwrite kubernetes.io/change-cause=\"v9.9: несуществующий образ\"
echo "Ждём 20 секунд..."; sleep 20
run "kubectl get pods $SEL   # новый Pod: ErrImagePull/ImagePullBackOff, три старых Running"
run kubectl rollout history deployment/$APP
run kubectl rollout undo deployment/$APP
run kubectl rollout status deployment/$APP
run kubectl get pods $SEL
run kubectl rollout history deployment/$APP
shot 6

say "Синхронизация файла с кластером: k8s/backend.yaml (образ 1.1)"
run kubectl apply -f k8s/backend.yaml
run kubectl rollout status deployment/$APP

# ---------- Бонус ----------
if [ "${1:-}" = "--bonus" ]; then
  say "Бонус. HPA"
  run minikube addons enable metrics-server
  echo "Ждём 90 секунд, пока появятся метрики..."; sleep 90
  run kubectl top pods
  run kubectl autoscale deployment $APP --cpu=50% --min=2 --max=4
  cat <<EOT

Откройте ВТОРОЙ терминал и запустите генератор нагрузки:
  kubectl run -i --tty load-generator --rm --image=busybox:1.28 --restart=Never -- \\
    /bin/sh -c "while sleep 0.01; do wget -q -O- http://$APP:5000/health; done"
Если загрузка ниже 50 %, в третьем окне запустите такой же с именем load-generator-2.
Здесь пойдёт kubectl get hpa --watch. Когда REPLICAS вырастет до 3–4,
сделайте СКРИНШОТ 7 и нажмите Ctrl+C.
EOT
  kubectl get hpa --watch
  echo
  read -rp "Остановите генераторы (Ctrl+C в их окнах) и нажмите Enter, чтобы удалить HPA..." _
  run kubectl delete hpa $APP
  run kubectl scale deployment/$APP --replicas=3
fi

say "Готово. Полный лог: logs/part2.log"
