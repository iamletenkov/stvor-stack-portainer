.DEFAULT_GOAL := help
export PROFILE ?= portainer
RELEASE_TARGETS := release-check release-build release-inspect release-push release-register release-publish
.PHONY: $(RELEASE_TARGETS)
.PHONY: help check lint test ci render inspect push register publish
help:
	@echo 'Ручной выпуск (PROFILE=portainer)'
	@echo 'make release-check     Проверить исходники, инструменты и настройки'
	@echo 'make release-build     Подготовить образы для выпуска'
	@echo 'make release-inspect   Показать версию, состав и образы'
	@echo 'make release-publish   Отправить образы и зарегистрировать пакет'
	@echo 'make release-push / release-register   Выполнить эти шаги отдельно'
	@echo 'make check     Проверить шаблоны, Compose и публикацию без сети'
	@echo 'make render    Подготовить два пакета в dist/ без сети'
	@echo 'make inspect   Проверить пакеты и показать состав без сети'
	@echo 'make push      Отправить образы в реестр проекта'
	@echo 'make register  Зарегистрировать подготовленные пакеты в Створе'
	@echo 'make publish   Подготовить пакеты, отправить образы и зарегистрировать выпуски'

check ci: lint test
lint:
	shellcheck scripts/*.sh
test:
	bash scripts/check.sh
render:
	bash scripts/release.sh render
inspect:
	bash scripts/release.sh inspect
push:
	bash scripts/release.sh push
register:
	bash scripts/release.sh register
publish:
	bash scripts/release.sh publish
$(RELEASE_TARGETS):
	sh scripts/release-profile.sh "$(@:release-%=%)"
