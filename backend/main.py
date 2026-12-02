import os

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from app.database import SessionLocal, init_database
from app.routes import auth_router, sessions_router, skills_router, analysis_router, analytics_router
from app.routes.skills import seed_skills

# Initialize FastAPI app
app = FastAPI(
    title="PocketCoach AI API",
    description="AI-Powered Real-Time Sports Technique Coach for Table Tennis & Boxing",
    version="1.0.0"
)

# CORS Configuration
# The frontend authenticates with a Bearer token (no cookies), so credentials are
# not needed. Starlette rejects every origin when allow_origins=["*"] is combined
# with allow_credentials=True, which broke all browser calls from the hosted frontend.
# Set CORS_ORIGINS to a comma-separated list (e.g. https://your-app.vercel.app)
# to restrict access; it defaults to allowing any origin.
cors_origins = [o.strip() for o in os.getenv("CORS_ORIGINS", "*").split(",") if o.strip()]

app.add_middleware(
    CORSMiddleware,
    allow_origins=cors_origins,
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

# Initialize database on startup
@app.on_event("startup")
async def startup_event():
    init_database()
    # Make sure the default skill library exists (no-op if already seeded)
    db = SessionLocal()
    try:
        await seed_skills(db)
    finally:
        db.close()
    print("Database initialized successfully")
    print("PocketCoach AI backend is running")

# Include routers
app.include_router(auth_router)
app.include_router(sessions_router)
app.include_router(skills_router)
app.include_router(analysis_router)
app.include_router(analytics_router)

# Root endpoint
@app.get("/")
async def root():
    return {
        "message": "Welcome to PocketCoach AI API",
        "version": "1.0.0",
        "sports": ["table_tennis", "boxing"],
        "docs": "/docs",
        "health": "/health"
    }

# Health check endpoint
@app.get("/health")
async def health_check():
    return {
        "status": "healthy",
        "service": "PocketCoach AI Backend"
    }

if __name__ == "__main__":
    import uvicorn
    uvicorn.run("main:app", host="0.0.0.0", port=int(os.getenv("PORT", "8080")), reload=True)
