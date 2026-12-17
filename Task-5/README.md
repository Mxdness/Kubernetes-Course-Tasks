# Task 5 — Health checks, rolling releases and GitOps

**GitOps repository** · [Mxdness/webapp-gitops](https://github.com/Mxdness/webapp-gitops) · branch `main` · Argo CD Application [webapp](argocd/application.yaml)

The [Helm chart](charts/webapp-stack) deploys two API Pods, one MySQL writer and two readers. The writer keeps its Task 3 data in `/data/webapp-mysql/write` on `minikube-m02`. Each reader uses a separate folder. Both MySQL Deployments keep the `webapp-mysql:task3` image.

| Configuration | API image | Readiness |
| --- | --- | --- |
| [First dev commit and rollback](environments/dev/values.yaml) | `webapp-api:task3` | `/health` |
| [Release](release/values.yaml) and [chart defaults](charts/webapp-stack/values.yaml) | `webapp-api:task5` | `/ready` checks the write and read Services |

- The API uses `/health` for startup and liveness. The image tag also sets `APP_VERSION`. Both MySQL roles use `mysqladmin ping` for startup and liveness and `SELECT 1` for readiness.
- Rolling updates allow one extra Pod and zero unavailable Pods. The shutdown hook sleeps for five seconds within a 30-second grace period.
- The scheduler prefers separate nodes for API Pods. The [disruption budget](charts/webapp-stack/templates/pdb.yaml) requires at least one available API Pod during voluntary evictions.
- Argo CD follows `main`, prunes deleted resources and corrects manual changes. Only the dev values change during the release.

![Task 5 architecture](images/architecture.png)

## Verified on 17 December 2026

Argo CD synchronized [commit 77e0f21](https://github.com/Mxdness/webapp-gitops/commit/77e0f217cc102a1d28756cf7f627852a88e485f7) on `main`. The final API version was `task5` with two ready replicas. All five original guestbook messages matched the pre-migration records.

The [client log](screenshots/traffic.txt) covers the release, self-healing, rollback, re-release and node drain from 20:55:46 to 20:58:51 Cairo time. It contains **342 responses and zero FAILED lines**. This samples `/api/info` every half second after the initial Helm handoff. [View the verification screenshots](#screenshots).

## Open the running lab

Use [the guestbook](http://localhost:8080), [API info](http://localhost:8080/api/info) and [Argo CD](https://localhost:8443/applications/argocd/webapp) while the two iTerm2 port-forwards are active. The Argo CD server uses a local self-signed certificate. The steps below are for replaying the exercise. **Once Argo CD owns the stack, skip the initial push, Helm uninstall and Argo CD install.**

If Docker Desktop or Minikube has stopped, start Docker Desktop first. Then run these commands from the course repository.

```sh
cd "$HOME/Kubernetes Course Tasks/Kubernetes-Course-Tasks/Task-5"
minikube start -p minikube
kubectl config use-context minikube
kubectl get nodes
kubectl get application webapp -n argocd
kubectl get pods -n webapp-stack
```

If the local connections have closed, restart one per iTerm2 tab.

```sh
kubectl --context minikube port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80
```

```sh
kubectl --context minikube port-forward -n argocd svc/argocd-server 8443:443
```

To verify the current release, go to [the final checks](#7-final-checks). Use the GitOps directory for `git log`.

## Reproduce the deployment

## 1. Prepare the images and check the chart

Start in this `Task-5` directory. This three-node Minikube cluster uses Kindnet, the NGINX Ingress Controller and the `webapp-stack` namespace. Keep the Task 3 images and data. Skip the Task 3 cleanup instructions.

```sh
TASK5="$PWD"
GITOPS="$TASK5/../../webapp-gitops"
minikube start
kubectl config use-context minikube
kubectl get nodes
helm list -n webapp-stack
kubectl get pods,ingress,pvc -n webapp-stack
kubectl get pv mysql-pv -o jsonpath='{.spec.hostPath.path}{"\n"}'
minikube ssh -n minikube-m02 -- ls /data/webapp-mysql

docker build -t webapp-api:task5 ./webapp
minikube image load webapp-api:task5
minikube image ls | grep webapp

helm lint charts/webapp-stack
helm template webapp charts/webapp-stack -n webapp-stack -f environments/dev/values.yaml | grep -E 'image:|path:'
helm template webapp charts/webapp-stack -n webapp-stack -f release/values.yaml | grep -E 'image:|path:|Probe:|preStop|maxSurge|maxUnavailable|minAvailable'
```

If the Task 3 images are missing, rebuild from `../Task-3/webapp` and `../Task-3/mysql` with tags `webapp-api:task3` and `webapp-mysql:task3`, then load each with `minikube image load`.

## 2. Publish the initial dev version

Create an **empty public** [webapp-gitops repository](https://github.com/new?name=webapp-gitops) under `Mxdness`. The prepared sibling folder contains just `charts/`, `environments/` and `argocd/`. If working from a fresh course checkout, recreate it with `mkdir -p "$GITOPS" && cp -R charts environments argocd "$GITOPS/"` from Task-5.

Use only the course test credentials in the chart. Keep private keys, backups and real credentials out of Git. Run these commands in the same terminal as step 1. Keep it in the GitOps folder for the remaining Git commands.

```sh
cd "$GITOPS"
git init -b main
git add charts environments argocd
git diff --cached --stat
git commit -m "Deploy webapp-stack with dev on task3"
git remote add origin https://github.com/Mxdness/webapp-gitops.git
git push -u origin main
```

## 3. Transfer ownership to Argo CD

Install the [pinned Argo CD chart](https://github.com/argoproj/argo-helm/releases/tag/argo-cd-10.20.12) first to minimize the time between uninstalling Task 3 and starting GitOps. This lab places the Argo CD components on the control-plane node so draining the worker leaves them running.

```sh
helm repo add argo https://argoproj.github.io/argo-helm
helm repo update
helm install argocd argo/argo-cd -n argocd --create-namespace --version 10.20.12 \
  --set-string 'global.nodeSelector.kubernetes\.io/hostname=minikube' --wait --timeout 12m
kubectl get pods -n argocd
```

Confirm the initial push succeeded, the existing Helm release is `webapp` and the expected `write/` folder exists. Save a database backup outside Git first. Keep the namespace and host directory. The handoff temporarily removes the app. Measure availability during the later rolling release and drain.

The old release owned developer RBAC, so restore those grants separately after uninstalling it. The existing Ingress rules already matched the chart. Apply the Argo CD Application once. Subsequent app releases go through Git.

```sh
helm uninstall webapp -n webapp-stack --wait
kubectl apply -f "$TASK5/../Task-3/k8s/rbac.yaml"
kubectl apply -f argocd/application.yaml
kubectl get application webapp -n argocd -w
```

Stop the watch with Ctrl+C at `Synced` and `Healthy`. In a separate terminal, retrieve the initial password privately and open [Argo CD](https://localhost:8443) as `admin`. Keep the password out of screenshots.

```sh
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
echo
kubectl port-forward -n argocd svc/argocd-server 8443:443
```

In another terminal, leave the Ingress connection running.

```sh
kubectl port-forward -n ingress-nginx svc/ingress-nginx-controller 8080:80
```

## 4. Release task5 under traffic

In a new terminal from `Task-5`, confirm `task3` and that the previously saved messages are available. Leave the [client loop](watch-version.sh) running through the drain.

```sh
curl -fsS http://localhost:8080/api/info
curl -fsS http://localhost:8080/api/messages
./watch-version.sh
```

In the GitOps terminal, change the image and readiness path together. The release file lives outside the GitOps repository so the initial dev commit stays on `task3`.

```sh
cp "$TASK5/release/values.yaml" environments/dev/values.yaml
git diff -- environments/dev/values.yaml
git add environments/dev/values.yaml
git commit -m "Release webapp-api task5 with database readiness"
git push
kubectl annotate application webapp -n argocd argocd.argoproj.io/refresh=normal --overwrite
kubectl get pods -n webapp-stack -l app=webapp-api -w
```

Watch for one new Pod at a time. Stop the watch after both replacements are ready. The loop should move from `task3` to `task5` without any `FAILED` lines.

## 5. Demonstrate self-healing and rollback

Scale manually and watch Argo CD restore the desired two replicas. Stop the watch at `2/2`.

```sh
kubectl scale deploy webapp-api -n webapp-stack --replicas=5
kubectl get deploy webapp-api -n webapp-stack -w
```

Confirm the latest commit is the release, then revert it. Wait for Argo CD to sync the new commit and for the loop to show only `task3` before continuing.

```sh
git log -1 --oneline
git revert --no-edit HEAD && git push
kubectl annotate application webapp -n argocd argocd.argoproj.io/refresh=normal --overwrite
kubectl get application webapp -n argocd -w
```

Confirm the rollback, then revert the rollback to finish on `task5`.

```sh
curl -fsS http://localhost:8080/api/info
git log --oneline -3
git revert --no-edit HEAD && git push
kubectl annotate application webapp -n argocd argocd.argoproj.io/refresh=normal --overwrite
kubectl get application webapp -n argocd -w
```

## 6. Drain a node

Wait for `task5`, two ready API Pods and one allowed disruption. Choose an API node other than **minikube-m02**. Prefer one without the Ingress Controller. Review other workloads on the chosen node because the drain evicts them and discards their `emptyDir` data.

```sh
kubectl get pods -n webapp-stack -o wide
kubectl get pods -n ingress-nginx -o wide
kubectl get pdb webapp-api -n webapp-stack
printf 'API node to drain: '
read -r NODE
kubectl get pods -A --field-selector "spec.nodeName=$NODE"
```

Keep the loop visible. If the Ingress Controller moves, restart its port-forward. Check the replacement Pods and uncordon the node even if the drain is interrupted.

```sh
if [ -n "$NODE" ] && [ "$NODE" != minikube-m02 ] && kubectl get pods -n webapp-stack -l app=webapp-api --field-selector "spec.nodeName=$NODE" -o name | grep -q .; then
  kubectl drain "$NODE" --ignore-daemonsets --delete-emptydir-data
  kubectl rollout status deploy/webapp-api -n webapp-stack --timeout=3m
  kubectl get pods -n webapp-stack -l app=webapp-api -o wide
  kubectl uncordon "$NODE"
fi
kubectl get nodes
```

## 7. Final checks

Expect running Argo CD Pods, a healthy synced Application, no Helm release in `webapp-stack`, and all nodes ready and schedulable. Check for `/ready /health`, three exec probes on each MySQL Deployment, surge 1, unavailable 0, `sleep 5`, a ready response, version `task5`, the original messages and the release history.

```sh
kubectl get pods -n argocd
kubectl get application webapp -n argocd
helm list -n webapp-stack
kubectl get deploy webapp-api -n webapp-stack -o jsonpath='{.spec.template.spec.containers[0].readinessProbe.httpGet.path} {.spec.template.spec.containers[0].livenessProbe.httpGet.path}{"\n"}'
kubectl describe deploy mysql-read mysql-write -n webapp-stack | grep -E 'Name:|Liveness|Readiness|Startup'
kubectl get deploy webapp-api -n webapp-stack -o jsonpath='{.spec.strategy.rollingUpdate}{"\n"}{.spec.template.spec.containers[0].lifecycle.preStop.exec.command}{"\n"}'
kubectl exec -n webapp-stack deploy/webapp-api -- python -c "import urllib.request; print(urllib.request.urlopen('http://localhost:8000/ready').read())"
curl -fsS http://localhost:8080/api/info
curl -fsS http://localhost:8080/api/messages
git -C "$HOME/Kubernetes Course Tasks/webapp-gitops" log --oneline -4
kubectl get pdb webapp-api -n webapp-stack
kubectl get nodes
```

## Screenshots

### Argo CD and release

The application showed Healthy and Synced with automatic synchronization enabled. All 13 resources were in sync.

![Argo CD showing webapp Healthy and Synced](screenshots/01-argocd.png)

The loop shows traffic switching between versions as new Pods became ready.

![iTerm2 version loop during the rolling update](screenshots/02-release.png)

### Self-healing

The desired count rose to five. Argo CD restored two before all five became ready.

![iTerm2 scale command and return to two replicas](screenshots/03-self-heal.png)

### Drain and recovery

With one disruption allowed, the drain evicted the API Pod on `minikube-m03`. The replacement ran on `minikube-m02` alongside MySQL. The other API Pod remained on `minikube`. All three nodes were Ready and schedulable afterward.

![iTerm2 PDB, drain, uncordon and client log](screenshots/04-drain.png)

![Full node names from scheduling events and traffic totals](screenshots/04-rescheduled.png)

### Verification index

| Course check | Observed result | Evidence |
| --- | --- | --- |
| 1–3 | Seven running Argo CD Pods, healthy synced Application and empty app Helm release list | [Argo CD and Helm](screenshots/05-argocd-status.png) |
| 4 | Readiness on `/ready`, liveness and startup on `/health` | [API checks](screenshots/06-api-checks.png) |
| 5 | Three exec probes on each MySQL Deployment | [MySQL probes](screenshots/07-mysql-probes.png) |
| 6–9 | Surge 1, unavailable 0, `sleep 5`, ready response and `task5` version | [Deployment and API](screenshots/06-api-checks.png) |
| 10 | 114 responses from `task3`, 228 from `task5`, zero failures | [Release](screenshots/02-release.png) · [Full log](screenshots/traffic.txt) |
| 11 | Desired replicas reverted from five to two | [Self-heal](screenshots/03-self-heal.png) |
| 12 | Git revert served `task3`, then reapplying the release restored `task5` | [Rollback](screenshots/09-rollback.png) · [Final Git history](screenshots/05-argocd-status.png) |
| 13–14 | Minimum one available, one disruption allowed, all nodes Ready after uncordon | [Drain](screenshots/04-drain.png) · [Scheduling events](screenshots/04-rescheduled.png) |
| 15 | Same five messages, retained PV and bound PVC | [Before](screenshots/00-task3.png) · [After](screenshots/08-messages.png) |

[Image and storage checks](screenshots/00-preflight.png) · [Helm handoff and initial GitOps sync](screenshots/00-handoff.png)
