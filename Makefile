.DEFAULT_GOAL := help
.PHONY: help check lint test ci render inspect push register publish
help:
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
