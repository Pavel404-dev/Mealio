from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request, status
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from sqlalchemy.exc import SQLAlchemyError

from app.api.v1.router import api_router
from app.api.v2.endpoints.meal_plans import generate_meal_plan_preview
from app.api.v2.router import api_router as api_v2_router
from app.core.config import get_settings
from app.db.session import check_database_connection, close_database_connection

settings = get_settings()


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncGenerator[None, None]:
    yield
    await close_database_connection()


app = FastAPI(
    title=settings.app_name,
    version=settings.app_version,
    lifespan=lifespan,
)

app.include_router(api_router)
app.include_router(api_v2_router)


@app.exception_handler(RequestValidationError)
async def request_validation_exception_handler(
    request: Request,
    exc: RequestValidationError,
) -> JSONResponse:
    errors_without_inputs = [
        {key: value for key, value in error.items() if key != "input"}
        for error in exc.errors()
    ]
    return JSONResponse(
        status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
        headers={"X-Mealio-Reason": "invalid_parameters"}
        if request.scope.get("endpoint") is generate_meal_plan_preview
        else None,
        content={"detail": jsonable_encoder(errors_without_inputs)},
    )


@app.get("/health")
async def health_check() -> dict[str, str]:
    return {
        "status": "ok",
        "service": "mealio-backend",
    }


@app.get("/health/db")
async def database_health_check() -> dict[str, str]:
    try:
        await check_database_connection()
    except SQLAlchemyError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail={
                "status": "error",
                "database": "unavailable",
            },
        ) from exc

    return {
        "status": "ok",
        "database": "connected",
    }
