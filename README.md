# SRE GitOps App

Учебный проект, реализующий полный цикл CI/CD и GitOps для Kubernetes: от Pull Request с автоматическими проверками до деплоя в несколько окружений через Argo CD, с безопасным откатом через Git и уведомлениями о статусе.

Стек: GitHub Actions, Docker, Trivy, GHCR, Helm, Argo CD, kind (локальный Kubernetes).

---

## Архитектура

```text
Developer
   |
   v (git push / Pull Request)
GitHub Repository (main branch)
   |
   +--> PR Checks (GitHub Actions)
   |      - Docker build
   |      - Smoke Test (test_app.sh)
   |      - Trivy vulnerability scan
   |      - Helm lint and template
   |      --> Blocks merge if checks fail (Branch Protection)
   |
   +--> Build, Scan, Push to GHCR (on merge to main)
          - Build Docker image with tag = Git SHA
          - Trivy vulnerability scan (exit-code 1)
          - Push image to GHCR
          - Update chart/values-dev.yaml via yq
          - Commit and push back to main (PAT_TOKEN)
          - paths-ignore prevents infinite CI loop
   |
   v (watch / pull)
Argo CD (inside kind cluster)
   |
   +--> root-app (App of Apps, watches argocd/ directory)
          +--> sre-app-dev (namespace: dev)
          +--> sre-app-prod (namespace: prod)
          +--> sre-app-staging (namespace: staging)
                 |
                 v
          Helm Chart (chart/) + values-*.yaml
                 |
                 v
          Kubernetes Deployments and Services
```

---

## Стек и инструменты

- CI: GitHub Actions
- Контейнеризация: Docker, базовый образ nginx:1.27-alpine
- Сканирование уязвимостей: Trivy
- Реестр образов: GHCR (ghcr.io)
- Упаковка приложений: Helm
- GitOps-контроллер: Argo CD (App of Apps)
- Локальный кластер: kind
- Уведомления: Argo CD Notifications, Telegram
- Управление версиями: Git, Branch Protection, Pull Requests

---

## Структура репозитория

```text
.
├── .github/
│   └── workflows/
│       ├── build-and-push.yml      # CI: сборка, скан, пуш, обновление values-dev.yaml
│       └── pr-checks.yml           # Проверки на Pull Request
├── argocd/
│   ├── application-dev.yaml        # Application для dev
│   ├── application-prod.yaml       # Application для prod
│   └── application-staging.yaml    # Application для staging
├── chart/
│   ├── Chart.yaml
│   ├── templates/
│   │   ├── deployment.yaml
│   │   └── service.yaml
│   ├── values.yaml                 # Значения по умолчанию
│   ├── values-dev.yaml             # Значения для dev (обновляется CI)
│   └── values-prod.yaml            # Значения для prod (обновляется через PR)
├── Dockerfile
├── index.html
├── test_app.sh                     # Smoke Test
├── root-app.yaml                   # Корневое Application для App of Apps
└── README.md
```

---

## Как работает пайплайн

### 1. Проверки на Pull Request

При создании или обновлении Pull Request в `main` запускается workflow `PR Checks`:

- Сборка Docker-образа с тегом `pr-check`
- Smoke Test: запуск контейнера, HTTP-запрос к приложению, проверка наличия ожидаемого текста в ответе
- Trivy: сканирование образа на уязвимости уровней CRITICAL и HIGH
- Helm Lint: проверка синтаксиса чарта с дефолтными и dev-значениями
- Helm Template: проверка рендеринга манифестов

Если хотя бы один шаг завершается ошибкой, кнопка Merge в Pull Request блокируется правилами Branch Protection.

### 2. Сборка и публикация после Merge

После слияния Pull Request в `main` запускается workflow `Build, Scan, Push to GHCR`:

1. Собирается Docker-образ с тегом, равным полному Git SHA (`${{ github.sha }}`).
2. Образ проверяется сканером Trivy. При обнаружении уязвимостей CRITICAL или HIGH с доступным исправлением пайплайн останавливается.
3. Образ публикуется в GHCR: `ghcr.io/<owner>/sre-gitops-app:<git-sha>`.
4. Утилитой `yq` обновляется поле `image.tag` в `chart/values-dev.yaml`.
5. Изменение коммитится и отправляется обратно в `main` с использованием Personal Access Token (`PAT_TOKEN`).
6. В workflow указан `paths-ignore` для `chart/values-dev.yaml`, чтобы коммит от CI не запускал новый цикл сборки.

### 3. Синхронизация через Argo CD

Корневое Application `root-app` отслеживает папку `argocd/` и создаёт дочерние Application:

- `sre-app-dev` (namespace `dev`, values `chart/values-dev.yaml`)
- `sre-app-prod` (namespace `prod`, values `chart/values-prod.yaml`)
- `sre-app-staging` (namespace `staging`, values `chart/values-dev.yaml`)

Для приложений включены автоматическая синхронизация, `prune` и `selfHeal`.

---

## Окружения и продвижение версий

| Окружение | Namespace | Values-файл | Способ обновления |
|---|---|---|---|
| dev | dev | chart/values-dev.yaml | Автоматически после Merge в main |
| staging | staging | chart/values-dev.yaml | Через App of Apps |
| prod | prod | chart/values-prod.yaml | Вручную через Pull Request (promotion) |

Процесс продвижения в prod:

1. Изменение проходит проверки в PR и попадает в `main`.
2. CI обновляет тег в `chart/values-dev.yaml`, Argo CD деплоит в `dev`.
3. После проверки версии в `dev` создаётся отдельная ветка.
4. В файле `chart/values-prod.yaml` тег меняется на проверенный Git SHA.
5. Создаётся Pull Request, проходят проверки, выполняется Merge.
6. Argo CD синхронизирует `sre-app-prod`, обновляя Deployment в namespace `prod`.

Прод не обновляется автоматически при каждом коммите в `main`.

---

## Откат изменений (Rollback)

Откат выполняется только через Git. Ручной откат в кластере (`kubectl rollout undo`) не используется, так как при включённом `selfHeal` Argo CD вернёт состояние из Git.

Порядок отката:

```bash
git checkout main
git pull origin main --no-rebase
git log --oneline -5 -- chart/values-prod.yaml
git checkout -b rollback/prod-previous
git revert <SHA_КОММИТА_ПРОМОУШЕНА> --no-edit
git push -u origin rollback/prod-previous
```

Далее создаётся Pull Request, проходят проверки, выполняется Merge. Argo CD видит возврат тега и откатывает Deployment.

---

## Безопасность и контроль качества

- Ветка `main` защищена правилом Branch Protection.
- Прямой push в `main` запрещён.
- Обязательны Pull Request и успешный статус-чек `build-and-scan`.
- Запрещён обход правил для администраторов (`Do not allow bypassing the above settings`).
- У CI нет доступа к кластеру Kubernetes; деплой выполняет только Argo CD.
- Для обновления `values-dev.yaml` используется отдельный `PAT_TOKEN`, так как стандартный `GITHUB_TOKEN` не может обходить защиту ветки.
- Образы тегируются Git SHA, тег `latest` не используется.
- Trivy настроен с `exit-code: 1`, `ignore-unfixed: true`, `severity: CRITICAL,HIGH`.

---

## App of Apps

Файл `root-app.yaml` расположен в корне репозитория (вне папки `argocd/`), чтобы избежать самоссылки.

Применение:

```bash
kubectl apply -f root-app.yaml
```

`root-app` автоматически создаёт Application по файлам в папке `argocd/`. Если удалить файл Application из Git, `root-app` удалит соответствующий Application из кластера (prune). Если удалить Application вручную, `root-app` пересоздаст его из Git (selfHeal).

---

## Уведомления

Настроен `argocd-notifications-controller` с отправкой уведомлений в Telegram.

Подписка задаётся аннотациями на Application, например:

```yaml
metadata:
  annotations:
    notifications.argoproj.io/subscribe.on-sync-succeeded.telegram: <channel_name>
    notifications.argoproj.io/subscribe.on-health-degraded.telegram: <channel_name>
```

Токен бота хранится в Secret `argocd-notifications-secret`, настройки сервиса и триггеры — в ConfigMap `argocd-notifications-cm`.

---

## Локальный запуск

### 1. Создание кластера kind

```bash
kind create cluster --name sre-lab
kubectl get nodes
```

### 2. Установка Argo CD

```bash
kubectl create namespace argocd
kubectl apply -n argocd --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/stable/manifests/install.yaml
kubectl wait --for=condition=Ready pods --all -n argocd --timeout=300s
```

### 3. Доступ к веб-интерфейсу Argo CD

```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Получение начального пароля:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d && echo
```

Логин: `admin`, пароль из вывода команды.

### 4. Применение корневого Application

```bash
kubectl apply -f root-app.yaml
kubectl get applications -n argocd
```

---

## Локальная проверка Helm-чарта

```bash
helm lint ./chart
helm lint ./chart -f ./chart/values-dev.yaml
helm template test-release ./chart -f ./chart/values-dev.yaml
```

---

## Известные особенности и решения

1. Бесконечный цикл CI.
   При использовании PAT_TOKEN коммит от CI воспринимается как пользовательский и запускает workflow повторно. Решение: в workflow указан `paths-ignore` для `chart/values-dev.yaml`.

2. Ошибка kind load docker-image: content digest not found.
   Причина: образ multi-platform, а локально скачана одна платформа. Решение: `docker save` и импорт через `ctr`:

```bash
docker save public.ecr.aws/docker/library/redis:8.10.1-alpine -o redis.tar
docker exec -i sre-lab-control-plane ctr --namespace=k8s.io images import - < redis.tar
rm redis.tar
```

3. Argo CD в состоянии Unknown/Degraded с ошибкой connection refused 10.96.214.245:6379.
   Причина: pod argocd-redis в ImagePullBackOff. Решение: скачать образ через mirror.gcr.io, перетегировать, загрузить в kind и пересоздать pod:

```bash
docker pull mirror.gcr.io/library/redis:8.10.1-alpine
docker tag mirror.gcr.io/library/redis:8.10.1-alpine \
  public.ecr.aws/docker/library/redis:8.10.1-alpine
docker save public.ecr.aws/docker/library/redis:8.10.1-alpine -o redis.tar
docker exec -i sre-lab-control-plane ctr --namespace=k8s.io images import - < redis.tar
rm redis.tar
kubectl delete pod -n argocd -l app.kubernetes.io/name=argocd-redis
```

4. Ошибка Argo CD app path does not exist.
   Причина: папка чарта не была отправлена в Git. Решение: выполнить `git pull origin main --no-rebase`, затем `git push origin main` через PR.

5. Values file недоступен из-за запрета пути ../.
   Причина: Argo CD запрещает выход за пределы директории чарта. Решение: хранить файлы значений внутри папки `chart/`.

6. Ошибка revert merge-коммита: no -m option was given.
   Решение: откатывать конкретный коммит по его SHA:

```bash
git log --oneline -5
git revert <SHA> --no-edit
```

7. Необходимость обхода защиты ветки для CI.
   Решение: создать Personal Access Token (classic) с правами repo и workflow, сохранить в Secret репозитория как PAT_TOKEN и использовать его в checkout. Отключить опцию Do not allow bypassing the above settings.

---

## Проверка готовности

Перед демонстрацией проекта убедиться:

- Ветка main защищена, прямой push невозможен.
- Pull Request без успешных проверок не мержится.
- PR Checks выполняет сборку, Smoke Test, Trivy и Helm Lint/Template.
- После Merge в main CI собирает образ с тегом Git SHA, сканирует его, публикует в GHCR и обновляет chart/values-dev.yaml.
- Argo CD синхронизирует sre-app-dev автоматически.
- Прод обновляется только через Pull Request с изменением chart/values-prod.yaml.
- Откат выполняется через git revert и последующий Pull Request.
- Ручные изменения в кластере откатываются Argo CD (selfHeal).
- Уведомления приходят в Telegram при успешной синхронизации и при деградации.
- Все Application в Argo CD находятся в состоянии Synced и Healthy.
