#!/usr/bin/env bash
# Лабораторная 7 (часть 1): ToDo backend в minikube.
# Запуск из корня репозитория todo-app:  bash lab/run-part1.sh
# На каждой паузе сделайте скриншот терминала и нажмите Enter.

set -u
cd "$(dirname "$0")/.."
mkdir -p logs
exec > >(tee -a logs/part1.log) 2>&1

APP=todo-backend
STEPS=lab/steps
PROMPT="$(whoami)@$(hostname -s) todo-app %"

say()  { printf '\n\033[1;36m=== %s ===\033[0m\n' "$*"; }
run()  { printf '\033[1;32m%s\033[0m \033[1;33m%s\033[0m\n' "$PROMPT" "$*"; eval "$@"; }
shot() { printf '\n\033[1;35m>>> СКРИНШОТ %s. Сделайте снимок и нажмите Enter...\033[0m' "$1"; read -r _; }

# ---------- Проверка окружения ----------
command -v minikube >/dev/null || { echo "minikube не установлен: brew install minikube"; exit 1; }
command -v kubectl  >/dev/null || { echo "kubectl не установлен: brew install kubectl"; exit 1; }
docker info >/dev/null 2>&1   || { echo "Docker не запущен: откройте Docker Desktop (open -a Docker) и подождите"; exit 1; }

# ---------- Задание 1 ----------
say "Задание 1. Запуск minikube и знакомство с кластером"
run docker ps
minikube status >/dev/null 2>&1 || run minikube start --driver=docker
run minikube status
echo "Ждём, пока узел станет Ready..."
kubectl wait --for=condition=Ready node --all --timeout=180s >/dev/null
run kubectl cluster-info
run kubectl get nodes -o wide
run kubectl get pods -n kube-system
shot 1

# ---------- Задание 2 ----------
say "Задание 2. Pod без Deployment"
run kubectl apply -f k8s/pod.yaml
echo "Ждём, пока Pod запустится..."
kubectl wait --for=condition=Ready pod/nginx-test --timeout=180s >/dev/null
run kubectl get pods
run "kubectl describe pod nginx-test | sed -n '/^Events:/,\$p'"
run kubectl delete pod nginx-test
run kubectl get pods
shot 2

# ---------- Задание 3 ----------
say "Задание 3. Backend: Deployment + Service"
run docker build -t $APP:1.0 .
run minikube image load $APP:1.0 || run minikube image build -t $APP:1.0 .
run "minikube image ls | grep todo"
run kubectl apply -f $STEPS/part1-backend.yaml
run kubectl rollout status deployment/$APP
run kubectl get all
shot 3

say "Открываем backend через minikube service"
minikube service $APP --url > logs/service-url.txt 2>/dev/null &
SVC=$!
URL=""
for _ in $(seq 1 30); do
  URL=$(grep -m1 -o 'http://[0-9.:]*' logs/service-url.txt 2>/dev/null || true)
  [ -n "$URL" ] && break
  sleep 1
done
printf '\033[1;32m%s\033[0m \033[1;33m%s\033[0m\n' "$PROMPT" "minikube service $APP --url"
[ -n "$URL" ] || { echo "minikube service не выдал адрес. Выполните вручную: minikube service $APP"; }
echo "$URL"
run curl -i "$URL/health"
open "$URL/health" 2>/dev/null || true
echo
echo "В браузере открылся $URL/health — сделайте скриншот браузера с ответом."
shot 4
kill $SVC 2>/dev/null

# ---------- Задание 4 ----------
say "Задание 4. Самовосстановление"
VICTIM=$(kubectl get pods -l app=$APP -o jsonpath='{.items[0].metadata.name}')
run kubectl get pods -l app=$APP
printf '\033[1;32m%s\033[0m \033[1;33m%s\033[0m\n' "$PROMPT" "kubectl get pods -w"
kubectl get pods -w &
WATCH=$!
sleep 2
printf '\033[1;32m%s\033[0m \033[1;33m%s\033[0m\n' "$PROMPT" "kubectl delete pod $VICTIM"
kubectl delete pod "$VICTIM" --wait=false
sleep 40
kill $WATCH 2>/dev/null; wait $WATCH 2>/dev/null
echo
run kubectl get pods -l app=$APP
shot 5

say "Готово. Полный лог: logs/part1.log. Кластер не удаляйте — часть 2 продолжает с ним."
