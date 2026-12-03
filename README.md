# todo-app

Учебный ToDo backend на Flask для курса DevOps Essentials: тесты на pytest, CI/CD в GitHub Actions (тесты и публикация образа в Docker Hub), развёртывание в Kubernetes (minikube).

**Автор:** Темирлан Асанов, группа COMSE-24

## Структура

```
app/                 Flask-приложение: /health, /todos
tests/               тесты pytest
Dockerfile
.github/workflows/   CI/CD: тесты → сборка и пуш образа в Docker Hub
k8s/                 манифесты Kubernetes
  pod.yaml             Pod без Deployment (лаб. 7, ч. 1)
  backend.yaml         Deployment + Service (итоговая версия)
  configmap.yaml       ConfigMap todo-config (лаб. 7, ч. 2)
  secret.example.yaml  шаблон Secret без пароля (лаб. 7, ч. 2)
lab/                 скрипты выполнения лабораторной 7 и промежуточные манифесты
docs/                отчёты и скриншоты
```

## Отчёты

- [Лабораторная 7, часть 1 — ToDo backend в minikube](docs/lab7-part1.md)
- [Лабораторная 7, часть 2 — ConfigMap, Secret, probes, масштабирование и rolling update](docs/lab7-part2.md)

## Запуск

```bash
# локально
pip install -r requirements.txt
python -m app.main          # http://localhost:5000/health
pytest -v

# в minikube
minikube start --driver=docker
minikube image build -t todo-backend:1.1 .
kubectl apply -f k8s/configmap.yaml
kubectl create secret generic todo-secret --from-literal=DB_USER=todo --from-literal=DB_PASSWORD='<пароль>'
kubectl apply -f k8s/backend.yaml
minikube service todo-backend
```
